// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import AVFoundation
import SessionUIKit

/// The round live camera preview shown while a video circle is being recorded
final class CircleRecordingView: UIView {
    static let ringPadding: CGFloat = 8
    
    private final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    
    let diameter: CGFloat
    private let recorder: CircleVideoRecorder
    private let onCameraSwitchFailed: () -> Void
    private var isSwitchingCamera: Bool = false
    
    // MARK: - UI
    
    private let cameraFace: UIView = UIView()
    private let previewView: PreviewView = PreviewView()
    private let snapshotView: UIImageView = UIImageView()
    private let trackLayer: CAShapeLayer = CAShapeLayer()
    private let progressLayer: CAShapeLayer = CAShapeLayer()
    
    private lazy var flipButton: UIButton = {
        let result: UIButton = UIButton(type: .custom)
        result.setImage(
            UIImage(systemName: "arrow.triangle.2.circlepath.camera")?.withRenderingMode(.alwaysTemplate),
            for: .normal
        )
        result.tintColor = .white
        result.backgroundColor = UIColor(red: 0.1, green: 0.11, blue: 0.11, alpha: 0.88)
        result.layer.cornerRadius = 24
        result.layer.borderWidth = 1
        result.layer.borderColor = UIColor(white: 1, alpha: 0.35).cgColor
        result.accessibilityLabel = "Switch camera"
        result.isHidden = true
        result.addTarget(self, action: #selector(flipCamera), for: .touchUpInside)
        
        return result
    }()
    
    // MARK: - Initialization
    
    init(
        diameter: CGFloat,
        recorder: CircleVideoRecorder,
        orientation: AVCaptureVideoOrientation,
        onCameraSwitchFailed: @escaping () -> Void
    ) {
        self.diameter = diameter
        self.recorder = recorder
        self.onCameraSwitchFailed = onCameraSwitchFailed
        
        let size: CGFloat = (diameter + (CircleRecordingView.ringPadding * 2))
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        
        set(.width, to: size)
        set(.height, to: size)
        
        let ringPath: CGPath = UIBezierPath(
            arcCenter: CGPoint(x: (size / 2), y: (size / 2)),
            radius: ((size / 2) - 2.5),
            startAngle: -(.pi / 2),
            endAngle: (.pi * 1.5),
            clockwise: true
        ).cgPath
        
        for ringLayer in [trackLayer, progressLayer] {
            ringLayer.path = ringPath
            ringLayer.fillColor = UIColor.clear.cgColor
            ringLayer.lineWidth = 3
            ringLayer.lineCap = .round
            ringLayer.opacity = 0
            layer.addSublayer(ringLayer)
        }
        trackLayer.strokeColor = UIColor(white: 1, alpha: 0.27).cgColor
        progressLayer.themeStrokeColor = .primary
        progressLayer.strokeEnd = 0
        
        cameraFace.frame = CGRect(
            x: CircleRecordingView.ringPadding,
            y: CircleRecordingView.ringPadding,
            width: diameter,
            height: diameter
        )
        cameraFace.backgroundColor = UIColor(white: 0.12, alpha: 1)
        cameraFace.layer.cornerRadius = (diameter / 2)
        cameraFace.clipsToBounds = true
        addSubview(cameraFace)
        
        for view in [previewView, snapshotView] {
            view.frame = cameraFace.bounds
            cameraFace.addSubview(view)
        }
        snapshotView.contentMode = .scaleAspectFill
        snapshotView.isHidden = true
        previewView.previewLayer.videoGravity = .resizeAspectFill
        previewView.previewLayer.session = recorder.session
        
        if previewView.previewLayer.connection?.isVideoOrientationSupported == true {
            previewView.previewLayer.connection?.videoOrientation = orientation
        }
        
        flipButton.frame = CGRect(x: (size - 48 - 13), y: (size - 48 - 13), width: 48, height: 48)
        addSubview(flipButton)
        
        alpha = 0
        transform = CGAffineTransform(translationX: (size * 0.35), y: (size * 0.5)).scaledBy(x: 0.25, y: 0.25)
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure("Use init(diameter:recorder:orientation:onCameraSwitchFailed:) instead.")
    }
    
    // MARK: - Animations
    
    /// Pops the circle out of the microphone button, the camera needs a moment to warm up so this happens before recording starts
    func open() {
        UIView.animate(
            withDuration: 0.42,
            delay: 0,
            usingSpringWithDamping: 0.72,
            initialSpringVelocity: 0.5,
            options: [.allowUserInteraction],
            animations: {
                self.alpha = 1
                self.transform = .identity
            }
        )
    }
    
    /// The camera really started recording: start filling the ring and gently "breathing"
    func recordingStarted() {
        trackLayer.opacity = 1
        progressLayer.opacity = 1
        
        let progress: CABasicAnimation = CABasicAnimation(keyPath: "strokeEnd")
        progress.fromValue = 0
        progress.toValue = 1
        progress.duration = VideoCircle.maxDuration
        progress.fillMode = .forwards
        progress.isRemovedOnCompletion = false
        progressLayer.add(progress, forKey: "progress")
        
        if !UIAccessibility.isReduceMotionEnabled {
            let breathing: CABasicAnimation = CABasicAnimation(keyPath: "transform.scale")
            breathing.fromValue = 1
            breathing.toValue = 1.025
            breathing.duration = 0.9
            breathing.autoreverses = true
            breathing.repeatCount = .infinity
            breathing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            cameraFace.layer.add(breathing, forKey: "breathing")
        }
        
        guard recorder.canSwitchCamera else { return }
        
        flipButton.isHidden = false
        flipButton.alpha = 0
        flipButton.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        UIView.animate(withDuration: 0.23, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
            self.flipButton.alpha = 1
            self.flipButton.transform = .identity
        })
    }
    
    /// Discarded: flick the circle away to the left while it shrinks and tilts
    func closeCancelled() {
        close(
            duration: 0.3,
            curve: .curveEaseIn,
            transform: CGAffineTransform(translationX: -(bounds.width * 0.9), y: 0)
                .rotated(by: -(14 * .pi / 180))
                .scaledBy(x: 0.5, y: 0.5)
        )
    }
    
    /// Sent: the circle drops toward the chat, shrinking as if it lands as a message
    func closeSent() {
        close(
            duration: 0.32,
            curve: .curveEaseOut,
            transform: CGAffineTransform(translationX: 0, y: (bounds.height * 0.55))
                .scaledBy(x: 0.35, y: 0.35)
        )
    }
    
    private func close(duration: TimeInterval, curve: UIView.AnimationOptions, transform: CGAffineTransform) {
        isUserInteractionEnabled = false
        cameraFace.layer.removeAnimation(forKey: "breathing")
        
        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [curve, .beginFromCurrentState],
            animations: {
                self.alpha = 0
                self.transform = transform
            },
            completion: { _ in
                self.previewView.previewLayer.session = nil
                self.removeFromSuperview()
            }
        )
    }
    
    // MARK: - Interaction
    
    @objc private func flipCamera() {
        guard !isSwitchingCamera else { return }
        
        isSwitchingCamera = true
        flipButton.isEnabled = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        
        let isMirrored: Bool = (previewView.previewLayer.connection?.isVideoMirrored == true)
        
        /// Cover the preview with the last frame so there is no black flash while the hardware changes over
        recorder.latestFrameImage { [weak self] image in
            guard let self = self else { return }
            
            self.snapshotView.image = image
            self.snapshotView.transform = (isMirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
            self.snapshotView.alpha = 1
            self.snapshotView.isHidden = (image == nil)
            
            UIView.transition(
                with: self.cameraFace,
                duration: 0.36,
                options: [
                    (UIAccessibility.isReduceMotionEnabled ? .transitionCrossDissolve : .transitionFlipFromRight),
                    .allowUserInteraction
                ],
                animations: {}
            )
            
            self.recorder.switchCamera { [weak self] didSwitch in
                /// The first frames of the new camera take a moment to arrive
                UIView.animate(
                    withDuration: 0.14,
                    delay: 0.25,
                    animations: { self?.snapshotView.alpha = 0 },
                    completion: { _ in
                        self?.snapshotView.isHidden = true
                        self?.snapshotView.image = nil
                        self?.flipButton.isEnabled = true
                        self?.isSwitchingCamera = false
                    }
                )
                
                if !didSwitch { self?.onCameraSwitchFailed() }
            }
        }
    }
}
