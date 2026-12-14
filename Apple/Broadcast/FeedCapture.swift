import AVFoundation
import SwiftUI

enum FeedSize: String, CaseIterable, Codable {
    case hd = "720p"
    case fullHD = "1080p"
    case ultraHD = "4K"
    var width: Int {
        switch self {
        case .hd: 1280
        case .fullHD: 1920
        case .ultraHD: 3840
        }
    }
    var height: Int { width * 9 / 16 }
    var size: CGSize { CGSize(width: width, height: height) }
}

extension StudioOutput {
    /// A video, camera, web page or another display is in the picture, so every frame can be different. Anything else
    /// changes only with the display itself, or slowly, as a clock does.
    @MainActor func hasMovingPicture(in store: StudioStore) -> Bool {
        let cues = [channels?.media, channels?.announcement, live].compactMap { $0 }
        if channels?.video != nil || cues.contains(where: { $0.liveSource != nil || $0.backgroundMedia?.isMovie == true }) { return true }
        let drawn = cues.filter { !$0.backgroundOnly }.flatMap { cue in cue.slide.objects.map { (object: $0, media: cue.objectMedia ?? []) } }
            + (channels?.overlays ?? []).flatMap { overlay in overlay.slide.objects.map { (object: $0, media: overlay.media) } }
            + store.presentationThemes.filter { $0.id == look?.stageLayoutID }.flatMap { theme in theme.elements.map { (object: $0, media: theme.media) } }
        return drawn.contains { object, media in
            if [.video, .videoInput, .web].contains(object.elementKind) { return true }
            switch object.styling.choice("fill_style", ObjectFillKind.none) {
            case .videoInput, .web, .screenPreview, .currentSlide: return true
            case .media:
                let id = object.styling.text("fill_media_id")
                return (media + store.service.media).contains { $0.id == id && $0.isMovie }
            default: return false
            }
        }
    }
}

@MainActor
final class FeedCapture {
    let size: FeedSize
    private let pool: CVPixelBufferPool
    private var lastOutput: StudioOutput?
    private var cached: CVPixelBuffer?
    private var moment = CaptureMoment()
    private var lastFrameWasChanging = false
    private var renderedAt = Date.distantPast

    /// Keyed captures leave the picture transparent where nothing shows, for NDI and SDI keying.
    let keyed: Bool

    init(size: FeedSize, keyed: Bool = false) throws {
        self.size = size
        self.keyed = keyed
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var created: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created) == kCVReturnSuccess, let created else {
            throw StudioError("The requested capture size is unavailable.")
        }
        pool = created
    }

    func image(for output: StudioOutput) -> CVPixelBuffer? {
        let moving = output.hasMovingPicture(in: ScreensSession.store)
        moment.update(output, size: size.size)
        let changing = moment.changing
        defer { lastFrameWasChanging = changing }
        // Clocks, timers and live text change on their own, so a still frame is reused for half a second at most.
        if !moving, !changing, !lastFrameWasChanging, let cached, lastOutput == output, Date().timeIntervalSince(renderedAt) < 0.5 { return cached }
        renderedAt = Date()
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer else {
            return nil
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer), width: size.width, height: size.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap)
        else { return nil }
        var source = output
        if keyed {
            // A key carries the words and graphics only; the switcher supplies the picture behind them.
            source.channels?.media = nil
            source.live?.mediaHidden = true
            if source.live?.backgroundOnly == true { source.live = nil }
            context.clear(CGRect(x: 0, y: 0, width: size.width, height: size.height))
        }
        let canvas = OutputSurface(output: source, animate: false, captureMoment: moment, transparent: keyed)
            .environment(\.capturesDeskMedia, true).environment(\.showsThisMac, true).frame(width: CGFloat(size.width), height: CGFloat(size.height))
        let renderer = ImageRenderer(content: canvas)
        renderer.proposedSize = ProposedViewSize(size.size)
        renderer.isOpaque = !keyed
        renderer.render { _, draw in draw(context) }
        cached = pixelBuffer
        lastOutput = output
        return pixelBuffer
    }

    func videoSample(_ image: CVPixelBuffer, at time: CMTime, fps: Int) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
                == noErr,
            let format
        else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: Int32(fps)), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let result = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample)
        return result == noErr ? sample : nil
    }
}

/// All writer access is serialized by the coordinator on the main actor. Compression runs in AVFoundation.
@MainActor
final class FeedRecording {
    let file: URL
    let start: CMTime
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private(set) var frameCount = 0
    var error: Error? { writer.error }

    init(file: URL, size: FeedSize, fps: Int, rate: Int, sound: Bool) throws {
        self.file = file
        writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        video = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: rate, AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 2, AVVideoAllowFrameReorderingKey: false
                ]
            ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw StudioError("The video encoder does not support this preset.") }
        writer.add(video)
        if sound {
            let track = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192_000
                ])
            track.expectsMediaDataInRealTime = true
            guard writer.canAdd(track) else { throw StudioError("The audio encoder is unavailable.") }
            writer.add(track)
            audio = track
        } else {
            audio = nil
        }
        guard writer.startWriting() else { throw writer.error ?? StudioError("Recording could not start.") }
        start = CMClockGetTime(CMClockGetHostTimeClock())
        writer.startSession(atSourceTime: start)
    }
    func append(_ sample: CMSampleBuffer) -> Bool {
        guard writer.status == .writing, sample.presentationTimeStamp >= start else { return false }
        if sample.formatDescription?.mediaType == .audio {
            guard let audio, audio.isReadyForMoreMediaData else { return false }
            return audio.append(sample)
        }
        guard video.isReadyForMoreMediaData, video.append(sample) else { return false }
        frameCount += 1
        return true
    }
    func finish() async throws {
        guard writer.status == .writing else { throw writer.error ?? StudioError("The recording stopped unexpectedly.") }
        guard frameCount > 0 else {
            writer.cancelWriting()
            throw StudioError("No video frames were recorded.")
        }
        writer.endSession(atSourceTime: CMClockGetTime(CMClockGetHostTimeClock()))
        video.markAsFinished()
        audio?.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? StudioError("Could not finish saving this recording.") }
    }
}
