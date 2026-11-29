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
        guard let source = CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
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
    var fitContents = false
    @Environment(\.displayScale) private var scale
    @Environment(\.capturesDeskMedia) private var capture
    @State private var decoded: CGImage?
    @State private var imageID: String?

    var body: some View {
        GeometryReader { geometry in
            let longestEdge = max(geometry.size.width, geometry.size.height) * scale
            let bucket = [320, 640, 1280, 2048, 4096].first { CGFloat($0) >= longestEdge } ?? 4096
            ZStack {
                if matte { Color.black }
                if asset.isMovie {
                    MovieBackdrop(asset: asset)
                } else if capture, let still = PhotoDecoder.shared.image(for: asset, edge: bucket) {
                    Image(decorative: still, scale: 1).resizable().aspectRatio(contentMode:fitContents ? .fit : .fill)
                } else if let decoded, imageID == asset.id {
                    Image(decorative: decoded, scale: 1).resizable().aspectRatio(contentMode:fitContents ? .fit : .fill)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .task(id: "\(asset.id)-\(bucket)") {
                guard !asset.isMovie, !capture else { return }
                let result = await Task.detached(priority: .userInitiated) { PhotoDecoder.shared.image(for: asset, edge: bucket) }.value
                guard !Task.isCancelled else { return }
                decoded = result
                imageID = asset.id
            }
        }
    }
}
