import AVFoundation
import Foundation

/// Soft loops for footage without a seamless loop in its edit. A video with soft_loop on plays, wherever it loops,
/// from a copy whose last two seconds (a third of a short clip) crossfade into its beginning, so the jump back cannot
/// be seen. The copy is made once in the background and kept in the cache; a video already playing switches to it
/// as soon as it is ready, at the same moment of the picture.
@MainActor
final class SoftLoops: ObservableObject {
    static let shared = SoftLoops()
    nonisolated static let crossfade = 2.0
    private var making = Set<String>()
    private var ready = Set<String>()
    @Published private(set) var failed: [String: String] = [:]

    /// The crossfade for a video of this length: two seconds, or a third of a short clip, so even a five-second
    /// loop blends.
    nonisolated static func fade(for duration: Double) -> Double { min(crossfade, duration / 3) }

    /// The crossfaded copy once it has been made, for a video already playing to switch to.
    func readyURL(for asset: MediaAsset) -> URL? {
        guard asset.adjustments?.softLoop == true else { return nil }
        if ready.contains(asset.id) { return url(for: asset) }
        guard FileManager.default.fileExists(atPath: url(for: asset).path) else { return nil }
        ready.insert(asset.id)
        return url(for: asset)
    }

    private func url(for asset: MediaAsset) -> URL {
        LibraryPaths.cache.appendingPathComponent("Soft Loops").appendingPathComponent(asset.id + ".mov")
    }

    func isReady(_ asset: MediaAsset) -> Bool { FileManager.default.fileExists(atPath: url(for: asset).path) }

    /// The file to play: the crossfaded copy when soft loop is on and the copy is ready, otherwise the original.
    func playableURL(for asset: MediaAsset, loops: Bool) -> URL {
        guard loops, asset.adjustments?.softLoop == true else { return asset.movieURL }
        let target = url(for: asset)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        // A video that cannot be blended (too short, or unreadable) plays as it is, without trying again.
        if failed[asset.id] == nil { make(asset, at: target) }
        return asset.movieURL
    }

    private func make(_ asset: MediaAsset, at target: URL) {
        guard making.insert(asset.id).inserted else { return }
        let source = asset.movieURL
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await Self.export(source, to: target)
                await MainActor.run {
                    self.making.remove(asset.id)
                    self.ready.insert(asset.id)
                }
            } catch {
                await MainActor.run {
                    self.making.remove(asset.id)
                    self.failed[asset.id] = error.localizedDescription
                }
            }
        }
    }

    /// Output time t shows the source at t + c, and over the last c seconds the source's first c seconds fade in on
    /// top, so the last frame matches the first.
    nonisolated static func export(_ source: URL, to target: URL) async throws {
        let original = AVURLAsset(url: source)
        let duration = try await original.load(.duration)
        guard let track = try await original.loadTracks(withMediaType: .video).first else { throw StudioError("The video has no picture.") }
        let fadeSeconds = fade(for: duration.seconds)
        guard fadeSeconds >= 0.25 else { throw StudioError("A soft loop needs a video at least a second long.") }
        let fade = CMTime(seconds: fadeSeconds, preferredTimescale: 600)
        let composition = AVMutableComposition()
        guard let body = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let tail = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw StudioError("The soft loop could not be made.") }
        let length = duration - fade
        try body.insertTimeRange(CMTimeRange(start: fade, duration: length), of: track, at: .zero)
        let blendStart = length - fade
        try tail.insertTimeRange(CMTimeRange(start: .zero, duration: fade), of: track, at: blendStart)
        let transform = try await track.load(.preferredTransform)
        let size = try await track.load(.naturalSize).applying(transform)
        body.preferredTransform = transform
        tail.preferredTransform = transform

        let first = AVMutableVideoCompositionInstruction()
        first.timeRange = CMTimeRange(start: .zero, duration: blendStart)
        let firstLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: body)
        firstLayer.setTransform(transform, at: .zero)
        first.layerInstructions = [firstLayer]
        let blend = AVMutableVideoCompositionInstruction()
        blend.timeRange = CMTimeRange(start: blendStart, duration: fade)
        let top = AVMutableVideoCompositionLayerInstruction(assetTrack: tail)
        top.setTransform(transform, at: blendStart)
        top.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: blend.timeRange)
        let bottom = AVMutableVideoCompositionLayerInstruction(assetTrack: body)
        bottom.setTransform(transform, at: blendStart)
        blend.layerInstructions = [top, bottom]

        let video = AVMutableVideoComposition()
        video.instructions = [first, blend]
        video.renderSize = CGSize(width: abs(size.width), height: abs(size.height))
        let rate = try await track.load(.nominalFrameRate)
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate > 0 ? rate.rounded() : 30))

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw StudioError("The soft loop could not be made.") }
        let temporary = target.deletingPathExtension().appendingPathExtension("partial.mov")
        try? FileManager.default.removeItem(at: temporary)
        session.outputURL = temporary
        session.outputFileType = .mov
        session.videoComposition = video
        await session.export()
        guard session.status == .completed else { throw session.error ?? StudioError("The soft loop could not be made.") }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
    }
}
