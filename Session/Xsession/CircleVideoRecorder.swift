// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import AVFoundation
import CoreImage
import SessionUtilitiesKit

/// Records a square video circle into a single mp4, the camera can be switched without interrupting the recording
///
/// `session` is only ever changed on `sessionQueue` and everything related to writing the file is only touched on `dataQueue`
final class CircleVideoRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    enum RecorderError: Error {
        case noCamera
        case noMicrophone
        case configurationFailed
    }
    
    let session: AVCaptureSession = AVCaptureSession()
    let canSwitchCamera: Bool
    
    private let sessionQueue: DispatchQueue = DispatchQueue(label: "xsession.circle.session", qos: .userInitiated)
    private let dataQueue: DispatchQueue = DispatchQueue(label: "xsession.circle.data", qos: .userInitiated)
    private let videoOutput: AVCaptureVideoDataOutput = AVCaptureVideoDataOutput()
    private let audioOutput: AVCaptureAudioDataOutput = AVCaptureAudioDataOutput()
    private let orientation: AVCaptureVideoOrientation
    private let outputUrl: URL
    
    // `sessionQueue` only
    private var cameraInput: AVCaptureDeviceInput?
    
    // `dataQueue` only
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var startTime: CMTime?
    private var lastVideoTime: CMTime = .invalid
    private var lastAudioTime: CMTime = .invalid
    private var isFinished: Bool = false
    private var latestFrame: CVPixelBuffer?
    private var onStarted: ((Error?) -> Void)?
    
    // MARK: - Initialization
    
    init(outputUrl: URL, orientation: AVCaptureVideoOrientation) {
        self.outputUrl = outputUrl
        self.orientation = orientation
        self.canSwitchCamera = (
            CircleVideoRecorder.camera(.front) != nil &&
            CircleVideoRecorder.camera(.back) != nil
        )
        
        super.init()
    }
    
    private static func camera(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }
    
    // MARK: - Recording
    
    /// Starts the camera and recording, `onStarted` is called on the main thread once the first frame has been recorded (or with an error)
    func start(preferFrontCamera: Bool, onStarted: @escaping (Error?) -> Void) {
        dataQueue.async { self.onStarted = onStarted }
        
        sessionQueue.async {
            do {
                try self.configureSession(preferFrontCamera: preferFrontCamera)
                try self.dataQueue.sync { try self.configureWriter() }
                self.session.startRunning()
            }
            catch { self.dataQueue.async { self.reportStarted(error) } }
        }
    }
    
    private func configureSession(preferFrontCamera: Bool) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        
        /// The app manages the audio session itself
        session.automaticallyConfiguresApplicationAudioSession = false
        
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        
        let preferred: AVCaptureDevice.Position = (preferFrontCamera ? .front : .back)
        let fallback: AVCaptureDevice.Position = (preferFrontCamera ? .back : .front)
        
        guard let camera: AVCaptureDevice = (CircleVideoRecorder.camera(preferred) ?? CircleVideoRecorder.camera(fallback)) else {
            throw RecorderError.noCamera
        }
        guard let microphone: AVCaptureDevice = AVCaptureDevice.default(for: .audio) else {
            throw RecorderError.noMicrophone
        }
        
        let cameraInput: AVCaptureDeviceInput = try AVCaptureDeviceInput(device: camera)
        let microphoneInput: AVCaptureDeviceInput = try AVCaptureDeviceInput(device: microphone)
        
        guard session.canAddInput(cameraInput) else { throw RecorderError.configurationFailed }
        session.addInput(cameraInput)
        self.cameraInput = cameraInput
        
        guard session.canAddInput(microphoneInput) else { throw RecorderError.configurationFailed }
        session.addInput(microphoneInput)
        
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: dataQueue)
        audioOutput.setSampleBufferDelegate(self, queue: dataQueue)
        
        guard session.canAddOutput(videoOutput) && session.canAddOutput(audioOutput) else {
            throw RecorderError.configurationFailed
        }
        session.addOutput(videoOutput)
        session.addOutput(audioOutput)
        configureVideoConnection()
    }
    
    /// Switching cameras creates a new connection so this has to be applied again each time
    private func configureVideoConnection() {
        guard let connection: AVCaptureConnection = videoOutput.connection(with: .video) else { return }
        
        if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        if connection.isVideoMirroringSupported {
            /// Only the preview is mirrored, like on Android
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }
    
    private func configureWriter() throws {
        guard !isFinished else { throw RecorderError.configurationFailed }
        
        try? FileManager.default.removeItem(at: outputUrl)
        
        let writer: AVAssetWriter = try AVAssetWriter(outputURL: outputUrl, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        
        let videoInput: AVAssetWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: VideoCircle.dimension,
                AVVideoHeightKey: VideoCircle.dimension,
                /// Crops the camera image to the same centered square the round preview shows
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: VideoCircle.videoBitRate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel
                ] as [String: Any]
            ]
        )
        videoInput.expectsMediaDataInRealTime = true
        
        let audioInput: AVAssetWriterInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: VideoCircle.audioBitRate
            ]
        )
        audioInput.expectsMediaDataInRealTime = true
        
        guard writer.canAdd(videoInput) && writer.canAdd(audioInput) else { throw RecorderError.configurationFailed }
        writer.add(videoInput)
        writer.add(audioInput)
        
        guard writer.startWriting() else { throw (writer.error ?? RecorderError.configurationFailed) }
        
        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
    }
    
    private func reportStarted(_ error: Error?) {
        let callback: ((Error?) -> Void)? = onStarted
        onStarted = nil
        DispatchQueue.main.async { callback?(error) }
    }
    
    // MARK: - Camera
    
    func switchCamera(completion: @escaping (Bool) -> Void) {
        sessionQueue.async {
            guard
                self.canSwitchCamera,
                let oldInput: AVCaptureDeviceInput = self.cameraInput,
                let camera: AVCaptureDevice = CircleVideoRecorder.camera(oldInput.device.position == .front ? .back : .front),
                let newInput: AVCaptureDeviceInput = try? AVCaptureDeviceInput(device: camera)
            else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            self.session.beginConfiguration()
            self.session.removeInput(oldInput)
            
            let didSwitch: Bool = self.session.canAddInput(newInput)
            self.session.addInput(didSwitch ? newInput : oldInput)
            self.cameraInput = (didSwitch ? newInput : oldInput)
            self.configureVideoConnection()
            self.session.commitConfiguration()
            
            if didSwitch { VideoCircle.prefersFrontCamera = (camera.position == .front) }
            
            DispatchQueue.main.async { completion(didSwitch) }
        }
    }
    
    /// The most recent camera frame, shown while the hardware switches to the other camera
    func latestFrameImage(completion: @escaping (UIImage?) -> Void) {
        dataQueue.async {
            let image: UIImage? = self.latestFrame.flatMap { buffer in
                let ciImage: CIImage = CIImage(cvPixelBuffer: buffer)
                
                return CIContext().createCGImage(ciImage, from: ciImage.extent).map { UIImage(cgImage: $0) }
            }
            DispatchQueue.main.async { completion(image) }
        }
    }
    
    // MARK: - Finishing
    
    /// Stops recording and provides the finished file on the main thread (`nil` if the recording failed)
    func finish(completion: @escaping (URL?) -> Void) {
        dataQueue.async {
            guard !self.isFinished else { return DispatchQueue.main.async { completion(nil) } }
            
            self.isFinished = true
            self.latestFrame = nil
            
            guard let writer: AVAssetWriter = self.writer, writer.status == .writing, self.startTime != nil else {
                self.writer?.cancelWriting()
                self.stopSession()
                return DispatchQueue.main.async { completion(nil) }
            }
            
            self.videoInput?.markAsFinished()
            self.audioInput?.markAsFinished()
            writer.finishWriting { [outputUrl = self.outputUrl] in
                let didSucceed: Bool = (writer.status == .completed)
                
                if !didSucceed { Log.error("[VideoCircle] Failed to finish recording due to error: \(String(describing: writer.error))") }
                
                DispatchQueue.main.async { completion(didSucceed ? outputUrl : nil) }
            }
            self.stopSession()
        }
    }
    
    /// Stops recording and throws the file away
    func cancel() {
        dataQueue.async {
            guard !self.isFinished else { return }
            
            self.isFinished = true
            self.latestFrame = nil
            self.onStarted = nil
            
            if self.writer?.status == .writing { self.writer?.cancelWriting() }
            
            try? FileManager.default.removeItem(at: self.outputUrl)
            self.stopSession()
        }
    }
    
    private func stopSession() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }
    
    // MARK: - Sample Buffers
    
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard
            !isFinished,
            CMSampleBufferDataIsReady(sampleBuffer),
            let writer: AVAssetWriter = writer
        else { return }
        guard writer.status == .writing else {
            /// The writer failed so there is nothing left to record to
            reportStarted(writer.error ?? RecorderError.configurationFailed)
            return
        }
        
        let time: CMTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        
        if output === videoOutput {
            latestFrame = CMSampleBufferGetImageBuffer(sampleBuffer)
            
            let isFirstFrame: Bool = (startTime == nil)
            
            if isFirstFrame {
                writer.startSession(atSourceTime: time)
                startTime = time
            }
            
            if
                videoInput?.isReadyForMoreMediaData == true,
                !lastVideoTime.isValid || time > lastVideoTime,
                videoInput?.append(sampleBuffer) == true
            {
                lastVideoTime = time
            }
            
            if isFirstFrame { reportStarted(nil) }
        }
        else if
            let startTime: CMTime = startTime,
            time >= startTime,
            !lastAudioTime.isValid || time > lastAudioTime,
            audioInput?.isReadyForMoreMediaData == true,
            audioInput?.append(sampleBuffer) == true
        {
            lastAudioTime = time
        }
    }
}
