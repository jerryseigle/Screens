import AVFoundation
import Combine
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
/// A still poster uses the defaults: from the start, looping, silent.
struct MoviePlayback: Equatable {
    var start = 0.0
    var end: Double?
    var rate = 1.0
    var loops = true
    /// The sound's volume, or nil to play silently.
    var volume: Float?
    /// The sound plays only while the video is by itself on the displays, not behind words.
    var quietBehindWords = false
    /// The video stops at its end while it is by itself on the displays, and loops otherwise.
    var stopsByItself = false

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
final class MovieFrames: ObservableObject {
    static let shared = MovieFrames()
    /// A video on the displays can be heard right now, as Auto Off and music ducking follow. A video set to have sound but
    /// with none in its file, turned all the way down, or stopped on its last frame doesn't count.
    @Published private(set) var soundPlaying = false
    private var quieting: Task<Void, Never>?
    private final class Playback {
        var player: AVPlayer
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        var lastFrame: CGImage?
        var lastRequest = Date()
        var endObserver: NSObjectProtocol?
        let url: URL
        private(set) var options: MoviePlayback
        init(url: URL, options: MoviePlayback) {
            self.url = url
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
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                guard let self else { return }
                guard self.options.loops else {
                    ended = true
                    MainActor.assumeIsolated { MovieFrames.shared.checkSound() }
                    return
                }
                player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
                player.play()
            }
            player.play()
        }

        /// Speed, sound and looping follow changes while the video plays, such as words appearing over it. Start and end
        /// apply from the next take.
        func update(_ next: MoviePlayback) {
            guard next != options else { return }
            let rateChanged = next.rate != options.rate
            options.rate = next.rate
            options.volume = next.volume
            options.loops = next.loops
            if ended, next.loops {
                ended = false
                player.seek(to: options.startTime, toleranceBefore: .zero, toleranceAfter: .zero)
                player.play()
            }
            applySound()
            if rateChanged {
                player.defaultRate = Float(next.rate)
                if player.rate != 0 { player.rate = Float(next.rate) }
            }
        }

        /// The video's sound on its way through Screens' sound engine, once it has some.
        private var sound: VideoSound?
        /// The tap is in place, so the player's own output is silent and the engine plays the sound.
        private var tapped = false
        /// The engine could not take the sound, so the player plays it itself.
        private var direct = false
        private var ended = false
        private var heard = false
        /// Checks in a row with no display asking for a frame. Counting checks, rather than time, means a busy moment in
        /// the app never cuts the sound of a video that is still showing.
        private var missed = 0
        private var offScreen: Bool { missed > 1 }
        /// Its file has sound, which is turned up and still playing.
        var audible: Bool { heard && !ended && (tapped || direct) }

        func requested() {
            lastRequest = Date()
            let returned = offScreen
            missed = 0
            if returned { applySound() }
        }

        /// Called several times a second: a video that was cleared goes quiet, even though its player stays ready a while.
        func checkShowing() {
            missed += 1
            if missed == 2 { applySound() }
        }

        private func applySound() {
            defer { Task { @MainActor in MovieFrames.shared.checkSound() } }
            // Video sound follows Settings › Audio: through the engine at the Video sound level, with the main level,
            // routing and delay applied in the mix. The player stays on the main device so both share one clock.
            let routing = MainActor.assumeIsolated { ScreensSessionAccess.store?.showSetup.audio } ?? AudioRouting()
            #if os(macOS)
            player.audioOutputDeviceUniqueID = routing.outputDeviceUID.isEmpty ? nil : routing.outputDeviceUID
            #endif
            guard !offScreen, let volume = options.volume else {
                // The engine's sound fades out by itself, so only a player playing its own is muted.
                if direct || !tapped { player.isMuted = true }
                sound?.setGain(0)
                heard = false
                return
            }
            let gain = AudioRouting.loudness(Double(volume)) * AudioRouting.loudness(routing.videoLevel)
            heard = gain > 0
            if sound == nil, !direct, let item = player.currentItem {
                player.isMuted = true
                let sound = MainActor.assumeIsolated { VideoSound.attach(to: item, player: player) }
                sound.ready = { [weak self] in
                    self?.tapped = true
                    self?.applySound()
                }
                sound.fallBack = { [weak self] in
                    self?.direct = true
                    self?.applySound()
                }
                self.sound = sound
            }
            sound?.setGain(Float(gain))
            if direct {
                player.isMuted = false
                player.volume = Float(gain * AudioRouting.loudness(routing.masterLevel))
            } else if tapped {
                player.isMuted = false
                player.volume = 1
            }
        }

        func refreshSound() { applySound() }
        deinit {
            if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
            player.pause()
            if let sound { Task { @MainActor in sound.close() } }
        }
    }
    private let posters = NSCache<NSString, CGImage>()
    private var playing: [String:Playback] = [:]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var cleanup: Timer?
    private var playRule = VideoPlayRule()
    private var displays: AnyCancellable?
    private init() { posters.totalCostLimit = 32 * 1024 * 1024 }

    /// How far a playing video is and how long it runs, for stage countdowns.
    func time(asset: MediaAsset, playbackID: String) -> (elapsed: Double, duration: Double)? {
        guard let playback = playing[playbackID] ?? playing[asset.id], let item = playback.player.currentItem else { return nil }
        let duration = (item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration).seconds
        let elapsed = item.currentTime().seconds
        guard duration.isFinite, elapsed.isFinite else { return nil }
        return (elapsed, duration)
    }

    /// Says at once when a video is heard, and a moment after the last one stops, so a video that follows another or
    /// switches to its soft loop doesn't let the inputs back in between.
    private func checkSound() {
        guard playing.values.contains(where: \.audible) != soundPlaying else { quieting?.cancel(); quieting = nil; return }
        guard soundPlaying else { soundPlaying = true; return }
        guard quieting == nil else { return }
        quieting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            quieting = nil
            if !playing.values.contains(where: \.audible) { soundPlaying = false }
        }
    }

    /// A video on the displays is by itself, not behind words, so unless someone chose otherwise it is heard and stops at
    /// its end.
    func playsByItself(_ takeID: String?) -> Bool {
        if displays == nil {
            displays = ScreensSessionAccess.store?.rawOutputChanges.sink { [weak self] in self?.playRule.follow($0) }
        }
        return playRule.playsByItself(takeID)
    }

    /// Applies a change of sound device or level to every playing video.
    func refreshSound() { playing.values.forEach { $0.refreshSound() } }
    func frame(asset: MediaAsset, moving: Bool, playbackID: String? = nil, options: MoviePlayback = .background) -> CGImage? {
        guard asset.isMovie else { return nil }
        let posterKey = (options.start > 0 ? "\(asset.id)@\(options.start)" : asset.id) as NSString
        if !moving, let poster = posters.object(forKey: posterKey) { return poster }
        guard (try? asset.prepareMovie()) != nil else { return nil }
        if moving {
            if cleanup == nil {
                cleanup = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.playing = self.playing.filter { Date().timeIntervalSince($0.value.lastRequest) < 3 }
                        self.playing.values.forEach { $0.checkShowing() }
                        self.checkSound()
                        if self.playing.isEmpty { self.cleanup?.invalidate(); self.cleanup = nil }
                    }
                }
            }
            let key = playbackID ?? asset.id
            var playback: Playback
            if let existing = playing[key] {
                existing.update(options)
                playback = existing
                // The soft loop copy was still being made when this video started: switch to it now, at the same
                // moment of the picture (the copy starts one crossfade into the original).
                if options.loops, existing.url == asset.movieURL, let blended = SoftLoops.shared.readyURL(for: asset) {
                    let duration = existing.player.currentItem?.duration.seconds ?? 0
                    let now = existing.player.currentTime().seconds
                    let replacement = Playback(url: blended, options: options)
                    if duration.isFinite, now.isFinite {
                        let at = max(0, now - SoftLoops.fade(for: duration))
                        replacement.player.seek(to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    replacement.lastFrame = existing.lastFrame
                    existing.player.pause()
                    playing[key] = replacement
                    playback = replacement
                }
            } else {
                playback = Playback(url: SoftLoops.shared.playableURL(for: asset, loops: options.loops), options: options)
                playing[key] = playback
            }
            playback.requested()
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
    @Environment(\.showsThisMac) private var here
    /// Redraws a still preview when its video finishes downloading.
    @ObservedObject private var arrivals = MediaArrivals.shared
    var body: some View {
        if play && !capture {
            TimelineView(.periodic(from: .now, by: 1/30)) { _ in picture(moving: true) }
        } else { picture(moving: play || capture) }
    }
    /// A video live on another Mac is heard there, not here, and one behind words stays quiet unless it was set to always play.
    private var options: MoviePlayback {
        let heardElsewhere = !here && OtherMac.shared.mac != nil
        let byItself = (playback.quietBehindWords || playback.stopsByItself) && MovieFrames.shared.playsByItself(playbackID)
        var settled = playback
        settled.quietBehindWords = false
        settled.stopsByItself = false
        if heardElsewhere || playback.quietBehindWords && !byItself { settled.volume = nil }
        if playback.stopsByItself { settled.loops = !byItself }
        return settled
    }
    private var clockKey: String? {
        guard let objectKey else { return playbackID }
        return (playbackID ?? "preview") + "/" + objectKey
    }
    @ViewBuilder private func picture(moving: Bool) -> some View {
        if let image = MovieFrames.shared.frame(asset: asset, moving: moving, playbackID: clockKey, options: options) {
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

extension MediaAdjustments {
    /// How a background video plays with these settings.
    var playback: MoviePlayback {
        var result = MoviePlayback()
        result.start = trimStart
        result.end = trimEnd.flatMap { $0 > trimStart ? $0 : nil }
        result.rate = rate
        result.loops = ending == .loop
        result.stopsByItself = endingChoice == .automatic
        result.volume = soundChoice == .off ? nil : Float(soundVolume)
        result.quietBehindWords = soundChoice == .automatic
        return result
    }
}
