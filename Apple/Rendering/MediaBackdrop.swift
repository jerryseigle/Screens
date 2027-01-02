import SwiftUI
import ImageIO

/// Cache decoded copies by output size so a service can contain full-size photos
/// without making every thumbnail keep a projector-size bitmap in memory.
private final class PhotoDecoder: @unchecked Sendable {
    static let shared = PhotoDecoder()
    private let images: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    func image(for asset: MediaAsset, edge: Int) -> CGImage? {
        let key = "\(asset.id)-\(edge)" as NSString
        if let previous = images.object(forKey: key) { return previous }
        // An image still being put into the library shows from its downloaded copy.
        let downloaded = asset.data.isEmpty ? asset.cloudCopy : nil
        guard let source = downloaded.map({ CGImageSourceCreateWithURL($0 as CFURL, nil) }) ?? CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: edge
        ]
        guard let result = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        images.setObject(result, forKey: key, cost: result.height * result.bytesPerRow)
        return result
    }
}

struct MediaBackdrop: View {
    let asset: MediaAsset
    var matte = true
    var scaling = MediaScaling.fill
    var playback = MoviePlayback.background
    /// A video object's ID, so it keeps its own clock.
    var objectKey: String?
    @Environment(\.displayScale) private var scale
    @Environment(\.capturesDeskMedia) private var capture
    @State private var decoded: CGImage?
    @State private var imageID: String?
    @ObservedObject private var arrivals = MediaArrivals.shared

    var body: some View {
        GeometryReader { geometry in
            let longestEdge = max(geometry.size.width, geometry.size.height) * scale
            let bucket = [320, 640, 1280, 2048, 4096].first { CGFloat($0) >= longestEdge } ?? 4096
            // A background uses the media's own adjustments; a video object keeps its object settings.
            let adjust = objectKey == nil ? asset.adjustments ?? MediaAdjustments() : nil
            let fit = adjust?.mediaScaling ?? scaling
            let play = adjust?.playback ?? playback
            ZStack {
                if matte { Color.black }
                Group {
                    if asset.isMovie {
                        MovieBackdrop(asset: asset, scaling: fit, playback: play, objectKey: objectKey)
                    } else if capture, let still = PhotoDecoder.shared.image(for: asset, edge: bucket) {
                        MediaPicture(image: Image(decorative: still, scale: 1), scaling: fit)
                    } else if let decoded, imageID == asset.id {
                        MediaPicture(image: Image(decorative: decoded, scale: 1), scaling: fit)
                    }
                }
                .modifier(MediaLook(adjustments: adjust, size: geometry.size))
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            // Clipping trims only what is drawn. Without this, the hidden part of a tall picture takes clicks meant for the
            // buttons around it.
            .contentShape(Rectangle())
            // An image that isn't here yet is looked for again as downloads arrive, and once its bytes are in the library.
            .task(id: "\(asset.id)-\(bucket)-\(asset.data.isEmpty ? arrivals.count : -1)") {
                guard !asset.isMovie, !capture else { return }
                let result = await Task.detached(priority: .userInitiated) { PhotoDecoder.shared.image(for: asset, edge: bucket) }.value
                guard !Task.isCancelled else { return }
                decoded = result
                imageID = asset.id
            }
        }
    }
}


/// Zoom, position, flips, color and blur from a media's adjustments.
private struct MediaLook: ViewModifier {
    let adjustments: MediaAdjustments?
    let size: CGSize

    func body(content: Content) -> some View {
        if let a = adjustments, a.changesPicture {
            content
                .frame(width: size.width, height: size.height)
                .scaleEffect(x: a.zoom * (a.flipHorizontal ? -1 : 1), y: a.zoom * (a.flipVertical ? -1 : 1))
                .offset(x: a.offsetX * size.width, y: a.offsetY * size.height)
                .brightness(a.brightness)
                .contrast(a.contrast)
                .saturation(a.saturation)
                .blur(radius: a.blur * size.width / 1920)
        } else {
            content
        }
    }
}
