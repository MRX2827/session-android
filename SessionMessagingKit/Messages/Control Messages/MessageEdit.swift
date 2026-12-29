// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import Foundation
import SessionUtilitiesKit

/// An Xsession extension which replaces the text of a message its author already sent
///
/// It travels as a length-delimited private field on the `Content` protobuf, so it is covered by the same encryption and sender
/// authentication as every other message. The format is shared with Xsession for Android (see `MessageEdit.kt`) and must not change:
/// ```
/// Content {
///     55001: {
///         1: uint64 originalTimestampMs
///         2: string body
///         3: string syncTarget (optional)
///     }
/// }
/// ```
public final class MessageEdit: ControlMessage {
    private enum CodingKeys: String, CodingKey {
        case originalTimestampMs
        case body
        case syncTarget
    }
    
    static let extensionFieldNumber: Int = 55001
    public static let maxBodyBytes: Int = 40_000
    
    public let originalTimestampMs: UInt64
    public let body: String
    public var syncTarget: String?
    
    public override var isSelfSendValid: Bool { true }
    
    // MARK: - Initialization
    
    public init(
        originalTimestampMs: UInt64,
        body: String,
        syncTarget: String? = nil,
        sentTimestampMs: UInt64? = nil,
        sender: String? = nil
    ) {
        self.originalTimestampMs = originalTimestampMs
        self.body = body
        self.syncTarget = syncTarget
        
        super.init(sentTimestampMs: sentTimestampMs, sender: sender)
    }
    
    // MARK: - Validation
    
    public override func validateMessage(isSending: Bool) throws {
        try super.validateMessage(isSending: isSending)
        
        guard originalTimestampMs > 0 && originalTimestampMs < UInt64(Int64.max) else {
            throw MessageError.missingRequiredField("originalTimestampMs")
        }
        guard (sentTimestampMs ?? 0) > originalTimestampMs else {
            throw MessageError.invalidMessage("Edit is older than the message it edits")
        }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MessageError.missingRequiredField("body")
        }
        guard body.utf8.count <= MessageEdit.maxBodyBytes else { throw MessageError.messageTooLarge }
        
        if let syncTarget: String = syncTarget {
            guard (try? SessionId(from: syncTarget))?.prefix == .standard else {
                throw MessageError.invalidMessage("Invalid edit sync target")
            }
        }
    }
    
    // MARK: - Codable
    
    required init(from decoder: Decoder) throws {
        let container: KeyedDecodingContainer<CodingKeys> = try decoder.container(keyedBy: CodingKeys.self)
        
        originalTimestampMs = try container.decode(UInt64.self, forKey: .originalTimestampMs)
        body = try container.decode(String.self, forKey: .body)
        syncTarget = try container.decodeIfPresent(String.self, forKey: .syncTarget)
        
        try super.init(from: decoder)
    }
    
    public override func encode(to encoder: Encoder) throws {
        try super.encode(to: encoder)
        
        var container: KeyedEncodingContainer<CodingKeys> = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(originalTimestampMs, forKey: .originalTimestampMs)
        try container.encode(body, forKey: .body)
        try container.encodeIfPresent(syncTarget, forKey: .syncTarget)
    }
    
    // MARK: - Proto Conversion
    
    public override class func fromProto(_ proto: SNProtoContent, sender: String, using dependencies: Dependencies) -> MessageEdit? {
        guard
            let fields: [WireField] = WireField.parse(proto.xsessionUnknownFields),
            case .bytes(let payload) = fields.first(where: { $0.number == extensionFieldNumber })?.value
        else { return nil }
        
        return MessageEdit(payload: payload)
    }
    
    public override func toProto() -> SNProtoContent? {
        let contentProto = SNProtoContent.builder()
        if let sigTimestampMs = sigTimestampMs { contentProto.setSigTimestamp(sigTimestampMs) }
        
        // DisappearingMessagesConfiguration
        setDisappearingMessagesConfigurationIfNeeded(on: contentProto)
        
        // Pro Content
        setProMessageIfNeeded(on: contentProto)
        
        do {
            try contentProto.mergeXsessionFields(serializedExtension())
            return try contentProto.build()
        } catch {
            Log.warn(.messageSender, "Couldn't construct message edit proto.")
            return nil
        }
    }
    
    // MARK: - Description
    
    /// **Note:** Deliberately excludes the content of the message
    public var description: String { "MessageEdit(originalTimestampMs: \(originalTimestampMs))" }
}

// MARK: - Wire Format

internal extension MessageEdit {
    struct WireField {
        enum Value {
            case varint(UInt64)
            case bytes(Data)
            case ignored
        }
        
        let number: Int
        let value: Value
        
        /// Returns `nil` if the data isn't a well-formed sequence of protobuf fields
        static func parse(_ data: Data) -> [WireField]? {
            let bytes: [UInt8] = Array(data)
            var index: Int = 0
            var result: [WireField] = []
            
            func readVarint() -> UInt64? {
                var value: UInt64 = 0
                var shift: UInt64 = 0
                
                while index < bytes.count && shift < 64 {
                    let byte: UInt8 = bytes[index]
                    index += 1
                    value |= (UInt64(byte & 0x7F) << shift)
                    
                    guard byte & 0x80 != 0 else { return value }
                    
                    shift += 7
                }
                
                return nil
            }
            
            while index < bytes.count {
                guard let key: UInt64 = readVarint(), (key >> 3) > 0, (key >> 3) <= UInt64(Int32.max) else { return nil }
                
                let number: Int = Int(key >> 3)
                
                switch key & 0x7 {
                    case 0:
                        guard let value: UInt64 = readVarint() else { return nil }
                        result.append(WireField(number: number, value: .varint(value)))
                        
                    case 1:
                        index += 8
                        result.append(WireField(number: number, value: .ignored))
                        
                    case 2:
                        guard
                            let length: UInt64 = readVarint(),
                            length <= UInt64(bytes.count - index)
                        else { return nil }
                        
                        let end: Int = (index + Int(length))
                        result.append(WireField(number: number, value: .bytes(Data(bytes[index..<end]))))
                        index = end
                        
                    case 5:
                        index += 4
                        result.append(WireField(number: number, value: .ignored))
                        
                    default: return nil
                }
                
                guard index <= bytes.count else { return nil }
            }
            
            return result
        }
        
        static func varint(_ value: UInt64) -> Data {
            var result: Data = Data()
            var remaining: UInt64 = value
            
            while remaining >= 0x80 {
                result.append(UInt8(remaining & 0x7F) | 0x80)
                remaining >>= 7
            }
            result.append(UInt8(remaining))
            
            return result
        }
        
        static func serialized(number: Int, varint value: UInt64) -> Data {
            return varint(UInt64(number) << 3) + varint(value)
        }
        
        static func serialized(number: Int, bytes: Data) -> Data {
            return varint((UInt64(number) << 3) | 2) + varint(UInt64(bytes.count)) + bytes
        }
    }
    
    convenience init?(payload: Data) {
        guard let fields: [WireField] = WireField.parse(payload) else { return nil }
        
        var timestampMs: UInt64 = 0
        var body: String?
        var syncTarget: String?
        
        for field in fields {
            switch (field.number, field.value) {
                case (1, .varint(let value)): timestampMs = value
                case (2, .bytes(let data)):
                    guard let value: String = String(data: data, encoding: .utf8) else { return nil }
                    body = value
                    
                case (3, .bytes(let data)):
                    guard let value: String = String(data: data, encoding: .utf8) else { return nil }
                    syncTarget = value
                    
                default: break
            }
        }
        
        guard let finalBody: String = body else { return nil }
        
        self.init(originalTimestampMs: timestampMs, body: finalBody, syncTarget: syncTarget)
    }
    
    /// The extension field itself (ie. including the `55001` key) ready to be merged into a serialized `Content`
    func serializedExtension() -> Data {
        var payload: Data = WireField.serialized(number: 1, varint: originalTimestampMs)
        payload.append(WireField.serialized(number: 2, bytes: Data(body.utf8)))
        
        if let syncTarget: String = syncTarget {
            payload.append(WireField.serialized(number: 3, bytes: Data(syncTarget.utf8)))
        }
        
        return WireField.serialized(number: MessageEdit.extensionFieldNumber, bytes: payload)
    }
}
