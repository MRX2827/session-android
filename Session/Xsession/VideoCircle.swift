// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import Foundation
import SessionMessagingKit

/// Video circles travel as ordinary mp4 attachments, so every other Session client simply shows a normal video. They are marked with a
/// filename prefix (part of the encrypted attachment metadata) which is shared with Xsession for Android
enum VideoCircle {
    static let filenamePrefix: String = "Session-VideoCircle_"
    static let maxDuration: TimeInterval = 60
    static let minDuration: TimeInterval = 1
    static let dimension: Int = 480
    static let videoBitRate: Int = 900_000
    static let audioBitRate: Int = 64_000
    
    private static let frontCameraKey: String = "xsessionVideoCircleFrontCamera"
    
    static var prefersFrontCamera: Bool {
        get { (UserDefaults.standard.object(forKey: frontCameraKey) as? Bool) ?? true }
        set { UserDefaults.standard.set(newValue, forKey: frontCameraKey) }
    }
    
    static func newFilename() -> String {
        let formatter: DateFormatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        
        return "\(filenamePrefix)\(formatter.string(from: Date())).mp4"
    }
    
    static func isCircle(_ attachment: Attachment) -> Bool {
        return (
            attachment.isVideo &&
            (attachment.sourceFilename ?? "").lowercased().hasPrefix(filenamePrefix.lowercased())
        )
    }
    
    /// The attachment to show as a circle, or `nil` if the message should be displayed normally (which includes circles that haven't
    /// finished downloading, as the standard view already handles progress and retrying)
    static func displayableAttachment(for cellViewModel: MessageViewModel) -> Attachment? {
        guard
            cellViewModel.attachments.count == 1,
            let attachment: Attachment = cellViewModel.attachments.first,
            attachment.isValid,
            isCircle(attachment)
        else { return nil }
        
        switch attachment.state {
            case .downloaded, .uploaded: return attachment
            case .uploading: return (cellViewModel.variant.isOutgoing ? attachment : nil)
            default: return nil
        }
    }
}
