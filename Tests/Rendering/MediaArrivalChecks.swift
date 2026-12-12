import AppKit
import AVFoundation
import SwiftUI
@testable import Screens

/// Checks that a preview already on screen shows its media once a download brings it, without reopening Screens.
/// Run with Scripts/check-media-arrival.sh after building the Mac app.
@main
@MainActor
struct MediaArrivalChecks {
    final class Holder: ObservableObject { @Published var asset: MediaAsset; init(_ asset: MediaAsset) { self.asset = asset } }
    struct Tile: View {
        @ObservedObject var holder: Holder
        var body: some View { MediaBackdrop(asset: holder.asset).frame(width: 160, height: 90) }
    }

    static func main() async throws {
        _ = NSApplication.shared
        let picture = try orangePNG()

        // The library gets the bytes, as it does once a workspace's media has synced.
        let filled = Holder(missing("image/png"))
        let first = show(filled)
        try await settle()
        precondition(!isOrange(first), "Nothing to show before the download.")
        filled.asset.data = picture
        filled.asset.cloudMissing = nil
        try await settle()
        precondition(isOrange(first), "An image stays black after its download.")

        // Each file shows as soon as it is here, before the rest of the workspace's media.
        for (type, data) in [("image/png", picture), ("video/mp4", try await orangeMovie())] {
            let waiting = Holder(missing(type))
            let file = CloudMediaCache.file(id: waiting.asset.id, mimeType: type)
            defer { try? FileManager.default.removeItem(at: file) }
            let view = show(waiting)
            try await settle()
            precondition(!isOrange(view), "Nothing to show before the download.")
            try FileManager.default.createDirectory(at: CloudMediaCache.folder, withIntermediateDirectories: true)
            try data.write(to: file)
            MediaArrivals.shared.count += 1
            try await settle()
            precondition(isOrange(view), "\(type) stays black after its download.")
        }
        print("Verified that previews on screen show their media once it downloads.")
    }

    static func missing(_ type: String) -> MediaAsset {
        MediaAsset(id: "arrival-check-" + UUID().uuidString, name: "Check", mimeType: type, data: Data(), cloudMissing: true)
    }

    static var windows: [NSWindow] = []
    static func show(_ holder: Holder) -> NSView {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 160, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
        let view = NSHostingView(rootView: Tile(holder: holder))
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        return view
    }

    static func settle() async throws { try await Task.sleep(nanoseconds: 900_000_000) }

    static func isOrange(_ view: NSView) -> Bool {
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
        return color.redComponent > 0.7 && color.blueComponent < 0.4
    }

    static func orangePNG() throws -> Data {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 90, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSColor.orange.setFill()
        NSRect(x: 0, y: 0, width: 160, height: 90).fill()
        NSGraphicsContext.current = nil
        return image.representation(using: .png, properties: [:])!
    }

    static func orangeMovie() async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let bytes = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<90 { for x in 0..<160 {
                let at = y * CVPixelBufferGetBytesPerRow(buffer!) + x * 4
                (bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]) = (0, 128, 255, 255)
            } }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return try Data(contentsOf: url)
    }
}
