import AppKit
import AVFoundation
import ScreenCaptureKit

/// Records a display or a part of it straight into an MP4 file (H.264, AAC microphone track)
/// with ScreenCaptureKit's SCRecordingOutput. No intermediate MOV, no re-encode.
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, @unchecked Sendable {
    struct Options {
        var target: CaptureTarget
        var microphoneID: String?
        var showClicks: Bool
        var frameRate: Int32 = 60
    }

    let outputURL: URL
    /// Called on the main queue when the stream ends without `stop()` (e.g. stopped from the system's
    /// screen sharing menu or the display went away).
    var onUnexpectedStop: ((Error?) -> Void)?

    private let options: Options
    private var stream: SCStream?
    private var configuration: SCStreamConfiguration?
    private var recordingOutput: SCRecordingOutput?
    private var finishContinuation: CheckedContinuation<Void, Error>?
    private var finished = false
    private var finishError: Error?
    private var stopping = false
    private let lock = NSLock()

    init(options: Options, outputURL: URL) {
        self.options = options
        self.outputURL = outputURL
    }

    func start() async throws {
        let content = try await ShareableContent.current()
        guard let displayID = options.target.displayID else { throw CaptureError.displayNotFound }
        let (filter, display) = try ShareableContent.displayFilter(displayID, in: content)
        let scale = CGFloat(filter.pointPixelScale)

        let config = SCStreamConfiguration()
        config.minimumFrameInterval = CMTime(value: 1, timescale: options.frameRate)
        config.showsCursor = true
        config.showMouseClicks = options.showClicks
        config.capturesAudio = false
        config.queueDepth = 6

        if case .region(let selection) = options.target {
            guard let screen = NSScreen.with(displayID: selection.displayID) else { throw CaptureError.displayNotFound }
            config.sourceRect = screen.captureRect(fromLocal: selection.rect)
            (config.width, config.height) = ShareableContent.pixelSize(points: selection.rect.size, scale: scale)
        } else {
            (config.width, config.height) = ShareableContent.pixelSize(
                points: CGSize(width: display.width, height: display.height), scale: scale)
        }

        if let mic = options.microphoneID {
            config.captureMicrophone = true
            config.microphoneCaptureDeviceID = mic
        }

        let recordingConfig = SCRecordingOutputConfiguration()
        recordingConfig.outputURL = outputURL
        recordingConfig.outputFileType = .mp4
        recordingConfig.videoCodecType = .h264

        configuration = config
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        let output = SCRecordingOutput(configuration: recordingConfig, delegate: self)
        try stream.addRecordingOutput(output)
        self.stream = stream
        self.recordingOutput = output
        try await stream.startCapture()
    }

    /// Moves the recorded region while recording. The size stays the same, so the video doesn't change dimensions.
    func move(to selection: ScreenSelection) async {
        guard let stream, let configuration, let screen = NSScreen.with(displayID: selection.displayID) else { return }
        configuration.sourceRect = screen.captureRect(fromLocal: selection.rect)
        try? await stream.updateConfiguration(configuration)
    }

    /// Stops capturing and waits until the MP4 file is finalized.
    func stop() async throws {
        lock.withLock { stopping = true }
        guard let stream else { return }
        try? await stream.stopCapture()
        try await waitForFinish()
    }

    private func waitForFinish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if finished {
                lock.unlock()
                if let finishError { continuation.resume(throwing: finishError) } else { continuation.resume() }
                return
            }
            finishContinuation = continuation
            lock.unlock()

            // Safety net in case the recording output never reports back.
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { [weak self] in
                self?.complete(with: nil)
            }
        }
    }

    private func complete(with error: Error?) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        finishError = error
        let continuation = finishContinuation
        finishContinuation = nil
        let wasStopping = stopping
        lock.unlock()

        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        if !wasStopping {
            DispatchQueue.main.async { [weak self] in self?.onUnexpectedStop?(error) }
        }
    }

    // MARK: SCRecordingOutputDelegate

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        complete(with: nil)
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        complete(with: error)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // The recording output still finalizes the file after this; only report errors if it doesn't.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.complete(with: error)
        }
    }
}
