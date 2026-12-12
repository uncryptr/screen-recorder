import AppKit
import AVFoundation
import ScreenCaptureKit
import X264Encoder

/// Records a display or a part of it into an MP4 file, encoding with x264 while recording.
///
/// The hardware encoder ScreenCaptureKit's own recording output uses has no quality setting and
/// writes 3 to 9 Mbit/s at Retina size. x264 at constant quality compresses screen content 5 to 6
/// times better; `veryfast` keeps up with 60 fps at Retina size with plenty of headroom.
final class Recorder: NSObject, SCStreamDelegate, SCStreamOutput, @unchecked Sendable {
    struct Options {
        var target: CaptureTarget
        var microphoneID: String?
        var showClicks: Bool
        var frameRate: Int32 = 60
        /// x264 constant quality; 18 keeps small text sharp.
        var crf: Float = 18
    }

    static let preset = "veryfast"

    let outputURL: URL
    /// Called on the main queue when the stream ends without `stop()` (e.g. stopped from the system's
    /// screen sharing menu or the display went away).
    var onUnexpectedStop: ((Error?) -> Void)?

    private let options: Options
    private var stream: SCStream?
    private var configuration: SCStreamConfiguration?

    /// Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "local.screen-recorder.capture", qos: .userInteractive)
    private var encoder: OpaquePointer?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var videoFormat: CMVideoFormatDescription?
    private var firstFrameTime: CMTime?
    private var lastFrame: CVPixelBuffer?
    private var lastEncodedPTS: Int64 = -1
    private var finished = false
    private var failure: Error?

    /// Shifts all timestamps so x264's decode timestamps (negative for the first frames when
    /// B-frames are used) stay positive in the file.
    private static let offset = CMTime(value: 1, timescale: 1)

    init(options: Options, outputURL: URL) {
        self.options = options
        self.outputURL = outputURL
    }

    enum RecorderError: LocalizedError {
        case encoder
        case writer(Error?)

        var errorDescription: String? {
            switch self {
            case .encoder: "The video encoder could not be started."
            case .writer(let error): error?.localizedDescription ?? "The video file could not be written."
            }
        }
    }

    func start() async throws {
        let content = try await ShareableContent.current()
        let config = SCStreamConfiguration()
        config.minimumFrameInterval = CMTime(value: 1, timescale: options.frameRate)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.showsCursor = true
        config.showMouseClicks = options.showClicks
        config.capturesAudio = false
        config.queueDepth = 8

        let filter: SCContentFilter
        switch options.target {
        case .window(let id):
            // Only this window, wherever it moves and whatever covers it.
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
            filter = SCContentFilter(desktopIndependentWindow: window)
            let info = SCShareableContent.info(for: filter)
            config.ignoreShadowsSingleWindow = true
            // The video keeps its size; a resized window is scaled to fit.
            config.scalesToFit = true
            config.preservesAspectRatio = true
            (config.width, config.height) = ShareableContent.pixelSize(points: info.contentRect.size,
                                                                       scale: CGFloat(info.pointPixelScale))
        case .region(let selection):
            guard let screen = NSScreen.with(displayID: selection.displayID) else { throw CaptureError.displayNotFound }
            let (displayFilter, _) = try ShareableContent.displayFilter(selection.displayID, in: content)
            filter = displayFilter
            config.sourceRect = screen.captureRect(fromLocal: selection.rect)
            (config.width, config.height) = ShareableContent.pixelSize(points: selection.rect.size,
                                                                       scale: CGFloat(filter.pointPixelScale))
        case .display(let id):
            let (displayFilter, display) = try ShareableContent.displayFilter(id, in: content)
            filter = displayFilter
            (config.width, config.height) = ShareableContent.pixelSize(
                points: CGSize(width: display.width, height: display.height), scale: CGFloat(filter.pointPixelScale))
        }
        if let mic = options.microphoneID {
            config.captureMicrophone = true
            config.microphoneCaptureDeviceID = mic
        }

        try setUpEncoderAndWriter(width: config.width, height: config.height)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if options.microphoneID != nil {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
        configuration = config
        self.stream = stream
        try await stream.startCapture()
    }

    private func setUpEncoderAndWriter(width: Int, height: Int) throws {
        guard let encoder = xs_open(Int32(width), Int32(height), Self.preset, options.crf, options.frameRate) else {
            throw RecorderError.encoder
        }
        self.encoder = encoder

        var sps: UnsafePointer<UInt8>?, pps: UnsafePointer<UInt8>?
        var spsSize: Int32 = 0, ppsSize: Int32 = 0
        xs_headers(encoder, &sps, &spsSize, &pps, &ppsSize)
        guard let sps, let pps else { throw RecorderError.encoder }
        var format: CMVideoFormatDescription?
        let pointers = [sps, pps]
        let sizes = [Int(spsSize), Int(ppsSize)]
        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers,
            parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw RecorderError.encoder }
        videoFormat = format

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        videoInput = video

        if options.microphoneID != nil {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            audio.expectsMediaDataInRealTime = true
            writer.add(audio)
            audioInput = audio
        }

        guard writer.startWriting() else { throw RecorderError.writer(writer.error) }
        writer.startSession(atSourceTime: Self.offset)
        self.writer = writer
    }

    /// Moves the recorded region while recording. The size stays the same, so the video doesn't change dimensions.
    func move(to selection: ScreenSelection) async {
        guard let stream, let configuration, let screen = NSScreen.with(displayID: selection.displayID) else { return }
        configuration.sourceRect = screen.captureRect(fromLocal: selection.rect)
        try? await stream.updateConfiguration(configuration)
    }

    /// Stops capturing and waits until the MP4 file is finalized.
    func stop() async throws {
        if let stream { try? await stream.stopCapture() }
        try await finish()
    }

    private func finish() async throws {
        let writer: AVAssetWriter? = queue.sync {
            guard !finished else { return nil }
            finished = true
            // Show the last frame until the moment recording stopped, not only until the screen last changed.
            if let lastFrame, let first = firstFrameTime {
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                encode(lastFrame, at: now - first)
            }
            if let encoder {
                var packet = xs_packet()
                while xs_flush(encoder, &packet) == 1 { append(packet) }
                xs_close(encoder)
                self.encoder = nil
            }
            lastFrame = nil
            videoInput?.markAsFinished()
            audioInput?.markAsFinished()
            return self.writer
        }
        guard let writer else { return }
        await writer.finishWriting()
        if writer.status == .failed { throw RecorderError.writer(writer.error) }
        if let failure { throw failure }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !finished, sampleBuffer.isValid else { return }
        switch type {
        case .screen: handleVideo(sampleBuffer)
        case .microphone: handleAudio(sampleBuffer)
        default: break
        }
    }

    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        // Only complete frames carry an image; idle frames mean nothing changed.
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
            let rawStatus = attachments.first?[.status] as? Int,
            SCFrameStatus(rawValue: rawStatus) == .complete,
            let pixelBuffer = sampleBuffer.imageBuffer else { return }

        let time = sampleBuffer.presentationTimeStamp
        if firstFrameTime == nil { firstFrameTime = time }
        encode(pixelBuffer, at: time - firstFrameTime!)
        lastFrame = pixelBuffer
    }

    private func encode(_ pixelBuffer: CVPixelBuffer, at time: CMTime) {
        guard let encoder else { return }
        let pts = Int64(time.seconds * 1_000_000)
        guard pts > lastEncodedPTS else { return }
        lastEncodedPTS = pts

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let y = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let uv = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else { return }

        var packet = xs_packet()
        let result = xs_encode(encoder,
                               y.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)),
                               uv.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)),
                               pts, &packet)
        if result == 1 { append(packet) }
    }

    private func append(_ packet: xs_packet) {
        guard let videoInput, let videoFormat, let data = packet.data, packet.size > 0 else { return }

        var block: CMBlockBuffer?
        let size = Int(packet.size)
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: size,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: size, flags: 0,
                                                 blockBufferOut: &block) == noErr,
              let block,
              CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) == noErr
        else { return }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: packet.pts, timescale: 1_000_000) + Self.offset,
            decodeTimeStamp: CMTime(value: packet.dts, timescale: 1_000_000) + Self.offset)
        var sampleSize = size
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: videoFormat,
                                        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
                                        sampleBufferOut: &sample) == noErr,
              let sample else { return }

        if packet.keyframe == 0,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_NotSync] = true
        }

        // Every encoded frame must make it into the file, or the following frames can't be decoded.
        var waited = 0
        while !videoInput.isReadyForMoreMediaData, waited < 200 {
            usleep(1000)
            waited += 1
        }
        if !videoInput.append(sample), let writer, writer.status == .failed {
            failure = RecorderError.writer(writer.error)
        }
    }

    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let audioInput, let first = firstFrameTime, audioInput.isReadyForMoreMediaData else { return }
        let time = sampleBuffer.presentationTimeStamp - first
        guard time >= .zero else { return }

        var timing = CMSampleTimingInfo(duration: sampleBuffer.duration, presentationTimeStamp: time + Self.offset,
                                        decodeTimeStamp: .invalid)
        var retimed: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer,
                                                    sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                    sampleBufferOut: &retimed) == noErr,
              let retimed else { return }
        audioInput.append(retimed)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task {
            try? await finish()
            DispatchQueue.main.async { [weak self] in self?.onUnexpectedStop?(error) }
        }
    }
}
