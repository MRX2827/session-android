// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit

/// What holding the microphone button records, a tap on the button switches between the two
public enum RecordingMode: String, Sendable {
    case voice
    case circle
    
    private static let defaultsKey: String = "xsessionRecordingMode"
    
    /// The mode is remembered between launches
    public static var saved: RecordingMode {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(RecordingMode.init(rawValue:)) ?? .voice }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
    
    public var icon: UIImage? {
        switch self {
            case .voice: return UIImage(named: "Microphone")
            case .circle: return RecordingMode.circleIcon
        }
    }
    
    /// A ring with a dot in the middle, the same icon as Xsession for Android
    private static let circleIcon: UIImage = {
        let size: CGSize = CGSize(width: 24, height: 24)
        
        return UIGraphicsImageRenderer(size: size)
            .image { _ in
                UIColor.black.set()
                
                let ring: UIBezierPath = UIBezierPath(ovalIn: CGRect(x: 2.5, y: 2.5, width: 19, height: 19))
                ring.lineWidth = 2
                ring.stroke()
                
                UIBezierPath(ovalIn: CGRect(x: 8.6, y: 8.6, width: 6.8, height: 6.8)).fill()
            }
            .withRenderingMode(.alwaysTemplate)
    }()
}
