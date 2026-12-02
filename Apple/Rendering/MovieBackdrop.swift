import AVFoundation
import CoreImage
import SwiftUI

private struct PlaysDeskMediaKey: EnvironmentKey { static let defaultValue = false }
private struct CapturesDeskMediaKey: EnvironmentKey { static let defaultValue = false }
private struct MediaPlaybackIDKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var mediaPlaybackID: String? {
        get { self[MediaPlaybackIDKey.self] }
        set { self[MediaPlaybackIDKey.self] = newValue }
    }
    var playsDeskMedia: Bool {
        get { self[PlaysDeskMediaKey.self] }
        set { self[PlaysDeskMediaKey.self] = newValue }
    }
    var capturesDeskMedia: Bool {
        get { self[CapturesDeskMediaKey.self] }
        set { self[CapturesDeskMediaKey.self] = newValue }
    }
}

/// How one video plays: its start and end points, speed, what it does at the end, and whether its sound is heard.
/// Background media uses the defaults: from the start, looping, silent.
struct MoviePlayback: Equatable {
    var start = 0.0
    var end: Double?
    var rate = 1.0
    var loops = true
    /// The sound's volume, or nil to play silently.
    var volume: Float?

    static let background = MoviePlayback()

    init() {}

    /// A video object's settings from the shared style options.
    init(style: ObjectStyle) {
        start = style.number("video_start") ?? 0
        end = style.number("video_end").flatMap { $0 > start ? $0 : nil }
        rate = style.number("video_rate") ?? 1
        loops = style.choice("video_ending", VideoEnding.loop) == .loop
        volume = style.flag("video_sound") ? Float(style.number("video_volume") ?? 1) : nil
    }

    var startTime: CMTime { CMTime(seconds: start, preferredTimescale: 600) }
}

/// The audience and the broadcast sample the same clock. Thumbnails only request a poster.
@MainActor
final class MovieFrames {
    static let shared = MovieFrames()
    private final class Playback {
        var player: AVPlayer
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        var lastFrame: CGImage?
        var lastRequest = Date()
        var endObserver: NSObjectProtocol?
        private(set) var options: MoviePlayback
        init(url: URL, options: MoviePlayback) {
            let item = AVPlayerItem(url: url)
            item.add(output)
            if let end = options.end { item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600) }
            player = AVPlayer(playerItem: item)
            self.options = options
            player.defaultRate = Float(options.rate)
            applySound()
            let start = options.startTime
            if options.start > 0 { player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) }
            // Without looping, the player pauses on the last frame by itself.
            if options.loops {
                endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
                    player?.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
                    player?.play()
                }
            }
            player.play()
        }

        /// Speed and sound follow edits while the video plays. Start, end and looping apply from the next take.
        func update(_ next: MoviePlayback) {
            guard next != options else { return }
            let rateChanged = next.rate != options.rate
            options.rate = next.rate
            options.volume = next.volume
            applySound()
            if rateChanged {
                player.defaultRate = Float(next.rate)
                if player.rate != 0 { player.rate = Float(next.rate) }
            }
        }

        private func applySound() {
            player.isMuted = options.volume == nil
            player.volume = options.volume ?? 0
        }
        deinit { if let endObserver { NotificationCenter.default.removeObserver(endObserver) }; player.pause() }
    }
    private let posters = NSCache<NSString, CGImage>()
    private var playing: [String:Playback] = [:]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var cleanup: Timer?
    private init() { posters.totalCostLimit = 32 * 1024 * 1024 }
    func frame(asset: MediaAsset, moving: Bool, playbackID: String? = nil, options: MoviePlayback = .background) -> CGImage? {
        guard asset.isMovie else { return nil }
        let posterKey = (options.start > 0 ? "\(asset.id)@\(options.start)" : asset.id) as NSString
        if !moving, let poster = posters.object(forKey: posterKey) { return poster }
        guard (try? asset.prepareMovie()) != nil else { return nil }
        if moving {
            if cleanup == nil {
                cleanup = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.playing = self.playing.filter { Date().timeIntervalSince($0.value.lastRequest) < 3 }
                        if self.playing.isEmpty { self.cleanup?.invalidate(); self.cleanup = nil }
                    }
                }
            }
            let key = playbackID ?? asset.id
            let playback: Playback
            if let existing = playing[key] {
                existing.update(options)
                playback = existing
            } else {
                playback = Playback(url: asset.movieURL, options: options)
                playing[key] = playback
            }
            playback.lastRequest = Date()
            let time = playback.output.itemTime(forHostTime: CACurrentMediaTime())
            if playback.output.hasNewPixelBuffer(forItemTime: time), let buffer = playback.output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                let image = CIImage(cvPixelBuffer: buffer)
                playback.lastFrame = context.createCGImage(image, from: image.extent)
            }
            if let frame = playback.lastFrame { return frame }
        }
        if let poster = posters.object(forKey: posterKey) { return poster }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: asset.movieURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1000, height: 1000)
        if let image = try? generator.copyCGImage(at: options.startTime, actualTime: nil) {
            posters.setObject(image, forKey: posterKey, cost: image.height * image.bytesPerRow)
            return image
        }
        return nil
    }
}

struct MovieBackdrop: View {
    let asset: MediaAsset
    var scaling = MediaScaling.fill
    var playback = MoviePlayback.background
    /// A video object's ID. Each object keeps its own clock, apart from the slide's background video.
    var objectKey: String?
    @Environment(\.playsDeskMedia) private var play
    @Environment(\.capturesDeskMedia) private var capture
    @Environment(\.mediaPlaybackID) private var playbackID
    var body: some View {
        if play && !capture {
            TimelineView(.periodic(from: .now, by: 1/30)) { _ in picture(moving: true) }
        } else { picture(moving: play || capture) }
    }
    private var clockKey: String? {
        guard let objectKey else { return playbackID }
        return (playbackID ?? "preview") + "/" + objectKey
    }
    @ViewBuilder private func picture(moving: Bool) -> some View {
        if let image = MovieFrames.shared.frame(asset: asset, moving: moving, playbackID: clockKey, options: playback) {
            MediaPicture(image: Image(decorative: image, scale: 1), scaling: scaling)
        } else { Color.black }
    }
}

/// A photo or video frame sized by the chosen scaling.
struct MediaPicture: View {
    let image: Image
    let scaling: MediaScaling
    var body: some View {
        switch scaling {
        case .fill: image.resizable().scaledToFill()
        case .fit: image.resizable().scaledToFit()
        case .stretch: image.resizable()
        }
    }
}
