// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import AVFoundation
import UniformTypeIdentifiers
import SessionUIKit
import SessionMessagingKit
import SessionUtilitiesKit

/// Everything which belongs to a single video circle recording
@MainActor final class CircleRecordingSession {
    let recorder: CircleVideoRecorder
    let view: CircleRecordingView
    var startDate: Date?
    var timer: Timer?
    var backgroundObserver: NSObjectProtocol?
    
    init(recorder: CircleVideoRecorder, view: CircleRecordingView) {
        self.recorder = recorder
        self.view = view
    }
}

extension ConversationVC {
    // MARK: - Recording
    
    /// The same hold / slide to cancel / lock gestures as voice messages, but recording the camera into a round preview
    @MainActor func startVideoCircleRecording() {
        let dependencies: Dependencies = viewModel.dependencies
        
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized && Permissions.microphone == .granted else {
            snInputView.hideVoiceMessageUI()
            Permissions.requestCameraPermissionIfNeeded(using: dependencies) { granted in
                guard granted else { return }
                
                DispatchQueue.main.async {
                    Permissions.requestMicrophonePermissionIfNeeded(using: dependencies)
                }
            }
            return
        }
        
        viewModel.stopAudio()
        VideoCircleView.stopActive()
        
        guard dependencies[singleton: .audioSession].startAudioActivity(recordVoiceMessageActivity) else {
            snInputView.hideVoiceMessageUI()
            return
        }
        
        let orientation: AVCaptureVideoOrientation = {
            switch view.window?.windowScene?.interfaceOrientation {
                case .landscapeLeft: return .landscapeLeft
                case .landscapeRight: return .landscapeRight
                case .portraitUpsideDown: return .portraitUpsideDown
                default: return .portrait
            }
        }()
        let recorder: CircleVideoRecorder = CircleVideoRecorder(
            outputUrl: URL(fileURLWithPath: dependencies[singleton: .fileManager].temporaryDirectory)
                .appendingPathComponent("\(UUID().uuidString).mp4"),
            orientation: orientation
        )
        let circleView: CircleRecordingView = CircleRecordingView(
            diameter: min(240, (min(view.bounds.width, view.bounds.height) * 0.66)),
            recorder: recorder,
            orientation: orientation,
            onCameraSwitchFailed: { [weak self] in
                self?.showCircleToast("xsessionCircleCameraSwitchFailed".localized())
            }
        )
        let session: CircleRecordingSession = CircleRecordingSession(recorder: recorder, view: circleView)
        circleRecordingSession = session
        
        view.addSubview(circleView)
        circleView.center(.horizontal, in: view)
        circleView.pin(.bottom, lessThanOrEqualTo: .top, of: footerControlsStackView, withInset: -Values.mediumSpacing)
        circleView.center(.vertical, in: view).setting(priority: .defaultHigh)
        view.layoutIfNeeded()
        circleView.open()
        
        /// The camera stops in the background so there would be nothing left to record
        session.backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.finishVideoCircleRecording(send: false) }
        }
        UIApplication.shared.isIdleTimerDisabled = true
        
        recorder.start(preferFrontCamera: VideoCircle.prefersFrontCamera) { [weak self, weak session] error in
            Task { @MainActor in
                /// The user may have released or cancelled while the camera was still starting
                guard let self = self, let session = session, self.circleRecordingSession === session else { return }
                
                if let error: Error = error {
                    Log.error(.conversation, "Couldn't record a video circle due to error: \(error).")
                    self.finishVideoCircleRecording(send: false)
                    self.showCircleToast("audioUnableToRecord".localized())
                    return
                }
                
                session.startDate = Date()
                session.view.recordingStarted()
                session.timer = Timer.scheduledTimer(withTimeInterval: VideoCircle.maxDuration, repeats: false) { [weak self] _ in
                    Task { @MainActor in self?.finishVideoCircleRecording(send: true) }
                }
            }
        }
    }
    
    @MainActor func finishVideoCircleRecording(send: Bool) {
        guard let session: CircleRecordingSession = circleRecordingSession else { return }
        
        circleRecordingSession = nil
        session.timer?.invalidate()
        session.backgroundObserver.map { NotificationCenter.default.removeObserver($0) }
        UIApplication.shared.isIdleTimerDisabled = false
        snInputView.hideVoiceMessageUI()
        
        let dependencies: Dependencies = viewModel.dependencies
        let duration: TimeInterval = (session.startDate.map { Date().timeIntervalSince($0) } ?? 0)
        
        guard send && duration >= VideoCircle.minDuration else {
            session.recorder.cancel()
            session.view.closeCancelled()
            dependencies[singleton: .audioSession].endAudioActivity(recordVoiceMessageActivity)
            
            if send { showCircleToast("messageVoiceErrorShort".localized()) }
            return
        }
        
        session.view.closeSent()
        session.recorder.finish { [weak self] url in
            Task { @MainActor in
                guard let self = self else { return }
                
                dependencies[singleton: .audioSession].endAudioActivity(self.recordVoiceMessageActivity)
                
                guard let url: URL = url else {
                    self.showCircleToast("audioUnableToRecord".localized())
                    return
                }
                
                let filename: String = VideoCircle.newFilename()
                
                self.sendMessage(
                    text: "",
                    attachments: [
                        PendingAttachment(
                            source: .media(
                                .videoUrl(url, .mpeg4Movie, filename, dependencies[singleton: .attachmentManager])
                            ),
                            utType: .mpeg4Movie,
                            sourceFilename: filename,
                            using: dependencies
                        )
                    ]
                )
            }
        }
    }
    
    @MainActor private func showCircleToast(_ text: String) {
        ToastController(text: text, background: .backgroundSecondary).presentToastView(
            fromBottomOfView: view,
            inset: (snInputView.bounds.height + Values.largeSpacing),
            duration: .milliseconds(2500)
        )
    }
    
    // MARK: - Editing
    
    @MainActor func edit(_ cellViewModel: MessageViewModel, completion: (() -> Void)?) {
        let threadId: String = cellViewModel.threadId
        let mnemonic: String? = (viewModel.state.threadInfo.isNoteToSelf ? nil : mnemonic)
        
        /// Give the context menu time to dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + (completion == nil ? 0 : ContextMenuVC.dismissDuration)) { [weak self] in
            completion?()
            
            guard let self = self, self.presentedViewController == nil, self.viewModel.state.threadId == threadId else { return }
            
            self.present(
                EditMessageSheet(cellViewModel: cellViewModel, mnemonic: mnemonic, using: self.viewModel.dependencies),
                animated: true
            )
        }
    }
}
