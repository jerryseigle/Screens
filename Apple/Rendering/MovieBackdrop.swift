import AVFoundation
import CoreImage
import SwiftUI

private struct PlaysDeskMediaKey: EnvironmentKey { static let defaultValue = false }
private struct CapturesDeskMediaKey: EnvironmentKey { static let defaultValue = false }
private struct MoviePosterOnlyKey: EnvironmentKey { static let defaultValue = false }
private struct MediaPlaybackIDKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var moviePosterOnly: Bool {
        get { self[MoviePosterOnlyKey.self] }
        set { self[MoviePosterOnlyKey.self] = newValue }
    }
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
        init(url: URL) {
            let item = AVPlayerItem(url: url)
            item.add(output)
            player = AVPlayer(playerItem: item)
            player.isMuted = true
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
            player.play()
        }
        deinit { if let endObserver { NotificationCenter.default.removeObserver(endObserver) }; player.pause() }
    }
    private let posters = NSCache<NSString, CGImage>()
    private var playing: [String:Playback] = [:]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var cleanup: Timer?
    private init() { posters.totalCostLimit = 32 * 1024 * 1024 }
    func frame(asset: MediaAsset, moving: Bool, playbackID: String? = nil) -> CGImage? {
        guard asset.isMovie else { return nil }
        if !moving, let poster = posters.object(forKey: asset.id as NSString) { return poster }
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
            let playback = playing[key] ?? Playback(url: asset.movieURL)
            playing[key] = playback
            playback.lastRequest = Date()
            let time = playback.output.itemTime(forHostTime: CACurrentMediaTime())
            if playback.output.hasNewPixelBuffer(forItemTime: time), let buffer = playback.output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                let image = CIImage(cvPixelBuffer: buffer)
                playback.lastFrame = context.createCGImage(image, from: image.extent)
            }
            if let frame = playback.lastFrame { return frame }
        }
        if let poster = posters.object(forKey: asset.id as NSString) { return poster }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: asset.movieURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1000, height: 1000)
        if let image = try? generator.copyCGImage(at: .zero, actualTime: nil) {
            posters.setObject(image, forKey: asset.id as NSString, cost: image.height * image.bytesPerRow)
            return image
        }
        return nil
    }
}

struct MovieBackdrop: View {
    let asset: MediaAsset
    @Environment(\.playsDeskMedia) private var play
    @Environment(\.capturesDeskMedia) private var capture
    @Environment(\.moviePosterOnly) private var posterOnly
    @Environment(\.mediaPlaybackID) private var playbackID
    var body: some View {
        if posterOnly {
            picture(moving: false)
        } else if play && !capture {
            TimelineView(.periodic(from: .now, by: 1/30)) { _ in picture(moving: true) }
        } else { picture(moving: play || capture) }
    }
    @ViewBuilder private func picture(moving: Bool) -> some View {
        if let image = MovieFrames.shared.frame(asset: asset, moving: moving, playbackID: playbackID) {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else { Color.black }
    }
}
