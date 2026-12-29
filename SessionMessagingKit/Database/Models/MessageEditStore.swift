// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import Foundation
import GRDB
import SessionNetworkingKit
import SessionUtilitiesKit

// MARK: - MessageEditStore

/// Applies message edits to the database, the rules match Xsession for Android (see `MessageEditDatabase.kt`)
public enum MessageEditStore {
    private static let maxFutureDriftMs: Int64 = (5 * 60 * 1000)
    private static let pendingLifetimeMs: Int64 = (2 * 24 * 60 * 60 * 1000)
    private static let maxPendingPerAuthor: Int = 100
    
    private struct PendingEdit: Decodable, FetchableRecord {
        let revision_ms: Int64
        let body: String
        let received_at_ms: Int64
    }
    
    /// Edits are only supported in one-to-one conversations (including Note to Self) and groups
    public static func supports(threadId: String, threadVariant: SessionThread.Variant) -> Bool {
        switch threadVariant {
            case .contact: return ((try? SessionId(from: threadId))?.prefix == .standard)
            case .group: return true
            case .legacyGroup, .community: return false
        }
    }
    
    public static func canEdit(
        variant: Interaction.Variant,
        state: Interaction.State,
        body: String?,
        expiresInSeconds: TimeInterval?
    ) -> Bool {
        guard
            variant == .standardIncoming || variant == .standardOutgoing,
            (body ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
            (expiresInSeconds ?? 0) <= 0
        else { return false }
        
        switch state {
            case .sending, .failed, .deleted: return false
            case .sent, .syncing, .failedToSync, .localOnly: return true
        }
    }
    
    // MARK: - Applying
    
    static func apply(
        _ db: ObservingDatabase,
        threadId: String,
        threadVariant: SessionThread.Variant,
        authorId: String,
        originalTimestampMs: Int64,
        revisionMs: Int64,
        body: String,
        using dependencies: Dependencies
    ) throws {
        let nowMs: Int64 = dependencies.networkOffsetTimestampMs()
        
        guard
            supports(threadId: threadId, threadVariant: threadVariant),
            revisionMs <= nowMs + maxFutureDriftMs
        else { return }
        
        if let target: Interaction = try fetchTarget(db, threadId: threadId, authorId: authorId, timestampMs: originalTimestampMs) {
            try update(db, target: target, revisionMs: revisionMs, body: body, using: dependencies)
            return
        }
        
        /// The swarm can deliver an edit before the original message, so keep the newest edit for each message for a while
        try db.execute(
            sql: "DELETE FROM xsession_pending_edits WHERE received_at_ms < ?",
            arguments: [nowMs - pendingLifetimeMs]
        )
        try db.execute(
            sql: """
                INSERT INTO xsession_pending_edits (thread_id, author, original_timestamp_ms, revision_ms, body, received_at_ms)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT (thread_id, author, original_timestamp_ms) DO UPDATE SET
                    revision_ms = excluded.revision_ms,
                    body = excluded.body,
                    received_at_ms = excluded.received_at_ms
                WHERE excluded.revision_ms > revision_ms
            """,
            arguments: [threadId, authorId, originalTimestampMs, revisionMs, body, nowMs]
        )
        try db.execute(
            sql: """
                DELETE FROM xsession_pending_edits
                WHERE thread_id = ? AND author = ? AND original_timestamp_ms IN (
                    SELECT original_timestamp_ms FROM xsession_pending_edits
                    WHERE thread_id = ? AND author = ?
                    ORDER BY received_at_ms DESC, original_timestamp_ms DESC
                    LIMIT -1 OFFSET ?
                )
            """,
            arguments: [threadId, authorId, threadId, authorId, maxPendingPerAuthor]
        )
    }
    
    static func applyPending(
        _ db: ObservingDatabase,
        threadId: String,
        threadVariant: SessionThread.Variant,
        authorId: String,
        originalTimestampMs: Int64,
        using dependencies: Dependencies
    ) throws {
        guard supports(threadId: threadId, threadVariant: threadVariant) else { return }
        
        let request: SQLRequest<PendingEdit> = SQLRequest<PendingEdit>(
            sql: """
                SELECT revision_ms, body, received_at_ms FROM xsession_pending_edits
                WHERE thread_id = ? AND author = ? AND original_timestamp_ms = ?
            """,
            arguments: [threadId, authorId, originalTimestampMs]
        )
        
        guard let pending: PendingEdit = try request.fetchOne(db) else { return }
        
        let nowMs: Int64 = dependencies.networkOffsetTimestampMs()
        
        if
            pending.received_at_ms >= (nowMs - pendingLifetimeMs),
            let target: Interaction = try fetchTarget(db, threadId: threadId, authorId: authorId, timestampMs: originalTimestampMs)
        {
            try update(db, target: target, revisionMs: pending.revision_ms, body: pending.body, using: dependencies)
        }
        
        try db.execute(
            sql: "DELETE FROM xsession_pending_edits WHERE thread_id = ? AND author = ? AND original_timestamp_ms = ?",
            arguments: [threadId, authorId, originalTimestampMs]
        )
    }
    
    // MARK: - Convenience
    
    private static func fetchTarget(
        _ db: ObservingDatabase,
        threadId: String,
        authorId: String,
        timestampMs: Int64
    ) throws -> Interaction? {
        return try Interaction
            .filter(Interaction.Columns.threadId == threadId)
            .filter(Interaction.Columns.authorId == authorId)
            .filter(Interaction.Columns.timestampMs == timestampMs)
            .filter(
                Interaction.Columns.variant == Interaction.Variant.standardIncoming ||
                Interaction.Columns.variant == Interaction.Variant.standardOutgoing
            )
            .fetchOne(db)
    }
    
    private static func update(
        _ db: ObservingDatabase,
        target: Interaction,
        revisionMs: Int64,
        body: String,
        using dependencies: Dependencies
    ) throws {
        let isFromCurrentUser: Bool = (target.authorId == dependencies[cache: .general].sessionId.hexString)
        
        guard
            let interactionId: Int64 = target.id,
            (target.variant == .standardOutgoing) == isFromCurrentUser,
            canEdit(
                variant: target.variant,
                state: target.state,
                body: target.body,
                expiresInSeconds: target.expiresInSeconds
            ),
            revisionMs > (target.xsessionEditedAtMs ?? 0)
        else { return }
        
        /// Don't keep showing a preview for a link which was edited out of the message
        let linkPreviewUrl: String? = target.linkPreviewUrl.flatMap { body.contains($0) ? $0 : nil }
        let hasMention: Bool = (
            target.hasMention ||
            Interaction.isUserMentioned(db, threadId: target.threadId, body: body, using: dependencies)
        )
        
        try Interaction
            .filter(id: interactionId)
            .updateAll(
                db,
                Interaction.Columns.body.set(to: body),
                Interaction.Columns.linkPreviewUrl.set(to: linkPreviewUrl),
                Interaction.Columns.hasMention.set(to: hasMention),
                Interaction.Columns.xsessionEditedAtMs.set(to: revisionMs)
            )
        db.addMessageEvent(id: interactionId, threadId: target.threadId, type: .updated(.edited(revisionMs)))
    }
}

// MARK: - Receiving

extension MessageReceiver {
    internal static func handleMessageEdit(
        _ db: ObservingDatabase,
        threadId: String,
        threadVariant: SessionThread.Variant,
        message: MessageEdit,
        decodedMessage: DecodedMessage,
        using dependencies: Dependencies
    ) throws {
        /// An edit has to respect the same length limits as the original message, one which doesn't is ignored
        guard
            processMessageBody(
                message.body,
                decodedMessage: decodedMessage,
                dependencies: dependencies
            ) == message.body
        else { return }
        
        try MessageEditStore.apply(
            db,
            threadId: threadId,
            threadVariant: threadVariant,
            authorId: decodedMessage.sender.hexString,
            originalTimestampMs: Int64(message.originalTimestampMs),
            revisionMs: Int64(decodedMessage.sentTimestampMs),
            body: message.body,
            using: dependencies
        )
    }
}

// MARK: - Sending

public enum MessageEditError: Error {
    case unavailable
    case tooLong
}

public extension MessageSender {
    /// Sends an edit and, only once it has been accepted by the network, updates the local copy of the message
    static func sendEdit(
        interactionId: Int64,
        threadId: String,
        threadVariant: SessionThread.Variant,
        expectedEditedAtMs: Int64?,
        body: String,
        using dependencies: Dependencies
    ) async throws {
        guard
            body.unicodeScalars.count <= dependencies[singleton: .sessionProManager].characterLimit,
            body.utf8.count <= MessageEdit.maxBodyBytes
        else { throw MessageEditError.tooLong }
        
        let isBlocked: Bool = (
            threadVariant == .contact &&
            dependencies.mutate(cache: .libSession) { $0.isContactBlocked(contactId: threadId) }
        )
        
        guard
            !isBlocked,
            MessageEditStore.supports(threadId: threadId, threadVariant: threadVariant)
        else { throw MessageEditError.unavailable }
        
        let maybeTarget: Interaction? = try await dependencies[singleton: .storage].read { db in
            try Interaction.fetchOne(db, id: interactionId)
        }
        
        guard
            let target: Interaction = maybeTarget,
            target.threadId == threadId,
            target.variant == .standardOutgoing,
            target.xsessionEditedAtMs == expectedEditedAtMs,
            MessageEditStore.canEdit(
                variant: target.variant,
                state: target.state,
                body: target.body,
                expiresInSeconds: target.expiresInSeconds
            )
        else { throw MessageEditError.unavailable }
        
        let nowMs: Int64 = await dependencies.networkOffsetTimestampMs()
        let revisionMs: Int64 = max(nowMs, target.timestampMs + 1, (target.xsessionEditedAtMs ?? 0) + 1)
        let destination: Message.Destination = (threadVariant == .group ?
            .group(publicKey: threadId) :
            .contact(publicKey: threadId)
        )
        
        try await MessageSender.send(
            message: MessageEdit(
                originalTimestampMs: UInt64(target.timestampMs),
                body: body,
                sentTimestampMs: UInt64(revisionMs)
            ),
            to: destination,
            namespace: destination.defaultNamespace,
            interactionId: nil,
            attachments: nil,
            authMethod: try Authentication.with(swarmPublicKey: threadId, using: dependencies),
            onEvent: MessageSender.standardEventHandling(using: dependencies),
            using: dependencies
        )
        
        try await dependencies[singleton: .storage].write { db in
            try MessageEditStore.apply(
                db,
                threadId: threadId,
                threadVariant: threadVariant,
                authorId: target.authorId,
                originalTimestampMs: target.timestampMs,
                revisionMs: revisionMs,
                body: body,
                using: dependencies
            )
        }
    }
}
