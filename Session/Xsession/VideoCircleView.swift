// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import AVFoundation
import UniformTypeIdentifiers
import SessionUIKit
import SessionMessagingKit
import SessionUtilitiesKit

/// Round in-chat player for a video circle
///
/// When idle it shows the first frame with a play button and the duration. A tap plays it with sound, tapping again pauses it, and at the
/// end (or when another circle starts) it returns to the idle state. Only one circle plays at a time
final class VideoCircleView: UIView {
    static let size: CGFloat = 200
    private static let inset: CGFloat = 4
    private static weak var activeView: VideoCircleView?
    
    let attachment: Attachment
    private let dependencies: Dependencies
    private let audioActivity: AudioActivity
    
    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    private var cleanupAsset: (() -> Void)?
    private var timeObserver: Any?
    private var notificationObservers: [NSObjectProtocol] = []
    private var isPlaying: Bool = false
    
    // MARK: - UI
    
    private let clippedView: UIView = UIView()
    private let videoContainer: UIView = UIView()
    private let ringLayer: CAShapeLayer = CAShapeLayer()
    private let playButton: UIView = UIView()
    private let durationChip: UIView = UIView()
    private let durationLabel: UILabel = UILabel()
    
    private lazy var thumbnailView: SessionImageView = {
        let result: SessionImageView = SessionImageView(dataManager: dependencies[singleton: .imageDataManager])
        result.contentMode = .scaleAspectFill
        
        return result
    }()
    
    // MARK: - Initialization
    
    init(attachment: Attachment, using dependencies: Dependencies) {
        self.attachment = attachment
        self.dependencies = dependencies
        self.audioActivity = AudioActivity(
            audioDescription: "Video circle",
            behavior: .playback,
            using: dependencies
        )
        
        super.init(frame: CGRect(x: 0, y: 0, width: VideoCircleView.size, height: VideoCircleView.size))
        
        setUpViewHierarchy()
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure("Use init(attachment:using:) instead.")
    }
    
    deinit {
        if let timeObserver: Any = timeObserver { player?.removeTimeObserver(timeObserver) }
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        player?.pause()
        cleanupAsset?()
    }
    
    private func setUpViewHierarchy() {
        let size: CGFloat = VideoCircleView.size
        let circleSize: CGFloat = (size - (VideoCircleView.inset * 2))
        
        set(.width, to: size)
        set(.height, to: size)
        
        isAccessibilityElement = true
        accessibilityIdentifier = "Video circle"
        accessibilityLabel = "video".localized()
        accessibilityTraits = [.button, .startsMediaSession]
        
        clippedView.backgroundColor = UIColor(white: 0.15, alpha: 1)
        clippedView.clipsToBounds = true
        clippedView.layer.cornerRadius = (circleSize / 2)
        addSubview(clippedView)
        clippedView.pin(to: self, withInset: VideoCircleView.inset)
        
        clippedView.addSubview(videoContainer)
        videoContainer.pin(to: clippedView)
        clippedView.addSubview(thumbnailView)
        thumbnailView.pin(to: clippedView)
        thumbnailView.loadThumbnail(size: .medium, attachment: attachment, using: dependencies)
        
        // Play button
        playButton.backgroundColor = UIColor(white: 0, alpha: 0.47)
        playButton.layer.cornerRadius = 26
        playButton.set(.width, to: 52)
        playButton.set(.height, to: 52)
        clippedView.addSubview(playButton)
        playButton.center(in: clippedView)
        
        let playIcon: UIImageView = UIImageView(image: UIImage(systemName: "play.fill"))
        playIcon.tintColor = .white
        playIcon.contentMode = .scaleAspectFit
        playIcon.set(.width, to: 22)
        playIcon.set(.height, to: 22)
        playButton.addSubview(playIcon)
        playIcon.center(.vertical, in: playButton)
        playIcon.center(.horizontal, in: playButton, withInset: 2)
        
        // Duration
        durationChip.backgroundColor = UIColor(white: 0, alpha: 0.51)
        durationChip.layer.cornerRadius = 10
        addSubview(durationChip)
        durationChip.pin(.leading, to: .leading, of: self, withInset: 14)
        durationChip.pin(.bottom, to: .bottom, of: self, withInset: -14)
        
        durationLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        durationLabel.textColor = .white
        durationChip.addSubview(durationLabel)
        durationLabel.pin(.top, to: .top, of: durationChip, withInset: 2)
        durationLabel.pin(.bottom, to: .bottom, of: durationChip, withInset: -2)
        durationLabel.pin(.leading, to: .leading, of: durationChip, withInset: 8)
        durationLabel.pin(.trailing, to: .trailing, of: durationChip, withInset: -8)
        showDuration(attachment.duration)
        
        // Progress ring
        ringLayer.path = UIBezierPath(
            arcCenter: CGPoint(x: (size / 2), y: (size / 2)),
            radius: ((size / 2) - 2.5),
            startAngle: -(.pi / 2),
            endAngle: (.pi * 1.5),
            clockwise: true
        ).cgPath
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.lineWidth = 3
        ringLayer.lineCap = .round
        ringLayer.strokeEnd = 0
        ringLayer.opacity = 0
        ringLayer.themeStrokeColor = .primary
        layer.addSublayer(ringLayer)
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer?.frame = videoContainer.bounds
    }
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        
        /// The view is briefly removed and added back when its cell updates, so only stop if it is still off-screen afterwards
        guard window == nil else { return }
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.window == nil else { return }
            
            self.stopAndReset(animated: false)
        }
    }
    
    // MARK: - Interaction
    
    /// Whether the point (in this view's coordinates) is on the round video
    func isOnCircle(_ point: CGPoint) -> Bool {
        return (hypot(point.x - bounds.midX, point.y - bounds.midY) <= (bounds.width / 2))
    }
    
    func togglePlayback() {
        guard let player: AVPlayer = player else { return startPlayback() }
        
        isPlaying.toggle()
        
        if isPlaying {
            _ = dependencies[singleton: .audioSession].startAudioActivity(audioActivity)
            player.play()
        }
        else { player.pause() }
        
        setPlayButton(visible: !isPlaying)
    }
    
    static func stopActive() {
        activeView?.stopAndReset(animated: true)
    }
    
    private func startPlayback() {
        guard
            let path: String = try? dependencies[singleton: .attachmentManager].path(for: attachment.downloadUrl),
            dependencies[singleton: .fileManager].fileExists(atPath: path),
            let assetInfo = AVURLAsset.asset(
                for: path,
                utType: .mpeg4Movie,
                sourceFilename: attachment.sourceFilename,
                using: dependencies
            )
        else { return Log.warn("[VideoCircle] Missing video file") }
        
        /// Only one circle talks at a time
        VideoCircleView.stopActive()
        VideoCircleView.activeView = self
        
        let item: AVPlayerItem = AVPlayerItem(asset: assetInfo.asset)
        let player: AVPlayer = AVPlayer(playerItem: item)
        let playerLayer: AVPlayerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = videoContainer.bounds
        videoContainer.layer.addSublayer(playerLayer)
        
        self.player = player
        self.playerLayer = playerLayer
        self.cleanupAsset = assetInfo.cleanup
        self.isPlaying = true
        
        for name in [Notification.Name.AVPlayerItemDidPlayToEndTime, Notification.Name.AVPlayerItemFailedToPlayToEndTime] {
            notificationObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolatedIfPossible { self?.stopAndReset(animated: true) }
                }
            )
        }
        
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolatedIfPossible { self?.updateProgress(time) }
        }
        
        /// Uses the playback category so the silent switch doesn't mute the circle
        _ = dependencies[singleton: .audioSession].startAudioActivity(audioActivity)
        player.play()
        
        setPlayButton(visible: false)
        ringLayer.opacity = 1
        UIView.animate(
            withDuration: 0.36,
            delay: 0,
            usingSpringWithDamping: 0.6,
            initialSpringVelocity: 0.4,
            options: [.allowUserInteraction],
            animations: { self.transform = CGAffineTransform(scaleX: 1.06, y: 1.06) }
        )
    }
    
    private func updateProgress(_ time: CMTime) {
        guard let item: AVPlayerItem = player?.currentItem else { return }
        
        let itemDuration: TimeInterval = item.duration.seconds
        let duration: TimeInterval = (itemDuration.isFinite && itemDuration > 0 ? itemDuration : (attachment.duration ?? 0))
        
        guard duration > 0 else { return }
        
        /// Hide the thumbnail once there is a real frame behind it
        if time.seconds > 0 && thumbnailView.alpha == 1 {
            UIView.animate(withDuration: 0.18) { self.thumbnailView.alpha = 0 }
        }
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.strokeEnd = CGFloat(min(1, max(0, time.seconds / duration)))
        CATransaction.commit()
        showDuration(max(0, duration - time.seconds))
    }
    
    /// Back to the idle state, this is safe to call when nothing is playing
    func stopAndReset(animated: Bool) {
        guard player != nil else { return }
        
        if let timeObserver: Any = timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        notificationObservers = []
        player?.pause()
        player = nil
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        cleanupAsset?()
        cleanupAsset = nil
        isPlaying = false
        dependencies[singleton: .audioSession].endAudioActivity(audioActivity)
        
        if VideoCircleView.activeView === self { VideoCircleView.activeView = nil }
        
        ringLayer.opacity = 0
        ringLayer.strokeEnd = 0
        thumbnailView.alpha = 1
        showDuration(attachment.duration)
        setPlayButton(visible: true)
        
        UIView.animate(withDuration: (animated ? 0.24 : 0), delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
            self.transform = .identity
        })
    }
    
    // MARK: - Convenience
    
    private func setPlayButton(visible: Bool) {
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
            self.playButton.alpha = (visible ? 1 : 0)
            self.playButton.transform = (visible ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5))
        })
    }
    
    private func showDuration(_ duration: TimeInterval?) {
        let seconds: Int = Int((duration ?? 0).rounded())
        durationLabel.text = String(format: "%d:%02d", (seconds / 60), (seconds % 60))
        durationChip.isHidden = (duration == nil)
    }
}

private extension MainActor {
    /// The callbacks which use this are always delivered on the main queue, `assumeIsolated` lets the compiler know that
    static func assumeIsolatedIfPossible(_ operation: @MainActor () -> Void) {
        MainActor.assumeIsolated(operation)
    }
}
