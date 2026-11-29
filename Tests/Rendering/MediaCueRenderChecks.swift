import AppKit
import CoreVideo
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import Screens

/// Run against the native Debug app. Sample the Media layer away from the centered lyrics.
@main
struct MediaCueRenderChecks {
    enum Pixel { case black, green, red }

    @MainActor static func main() throws {
        _ = NSApplication.shared
        let store = StudioStore(storageURL: nil)
        let slides = store.selectedItem!.slides
        let green = try importColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1), into: store)
        let red = try importColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1), into: store)
        try store.perform("set_slide_media", ["slide_id": slides[0].id, "media_id": green])
        func take(_ index: Int) throws { try store.perform("show_slide", ["slide_id": slides[index].id, "output_id": "main"]) }

        try take(2)
        try verify(store.outputs[0], expected: .black)
        try store.perform("show_media", ["media_id": red, "output_id": "main"])
        let redTake = store.outputs[0].visibleMedia?.takeID
        try take(3)
        try verify(store.outputs[0], expected: .red)
        precondition(store.outputs[0].visibleMedia?.takeID == redTake)
        try take(0)
        let greenTake = store.outputs[0].visibleMedia?.takeID
        try verify(store.outputs[0], expected: .green)
        try take(2)
        try verify(store.outputs[0], expected: .green)
        precondition(store.outputs[0].visibleMedia?.takeID == greenTake)
        try store.perform("show_media", ["media_id": red, "output_id": "stage"])
        try store.perform("clear_output_channel", ["channel": "media", "output_id": "main"])
        try take(4)
        try verify(store.outputs[0], expected: .black)
        try verify(store.outputs[1], expected: .red)
        try verifyIndividualMediaClear(store: store, assetID: green)
        print("Audience and capture pixels verified for skipped cues, library playback, cue replacement, persistence, clear and independent outputs.")
    }

    @MainActor private static func verifyIndividualMediaClear(store: StudioStore, assetID: String) throws {
        try store.perform("set_transition_override", ["scope": "asset", "target_id": assetID,
                                                      "channel": "media", "kind": "dissolve", "duration": 2.0])
        try store.perform("show_media", ["media_id": assetID, "output_id": "main"])
        var moment = CaptureMoment()
        let size = CGSize(width: 160, height: 90)
        func green(at time: TimeInterval) -> CGFloat {
            let view = ZStack { Color.black; moment.media.content(at: time) }
                .environment(\.capturesDeskMedia, true).frame(width: size.width, height: size.height)
            let image = ImageRenderer(content: view).cgImage!
            return NSBitmapImageRep(cgImage: image).colorAt(x: 80, y: 45)!.usingColorSpace(.deviceRGB)!.greenComponent
        }
        moment.update(store.outputs[0], size: size, at: 0)
        try store.perform("clear_output_channel", ["channel": "media", "output_id": "main"])
        moment.update(store.outputs[0], size: size, at: 2)
        precondition(!store.outputs[0].isActive(.media) && moment.media.settings.duration == 2)
        let start = green(at: 2), halfway = green(at: 3), end = green(at: 4)
        precondition(start > 0.95 && (0.35...0.85).contains(halfway) && end < 0.01,
                     "Expected a two-second media fade. Green samples were \(start), \(halfway), \(end).")
        try store.perform("clear_output", ["output_id": "main"])
        moment.update(store.outputs[0], size: size, at: 3)
        precondition(green(at: 3) < 0.01 && !moment.changing)
    }

    @MainActor static func importColor(_ color: CGColor, into store: StudioStore) throws -> String {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let bytes = NSMutableData()
        let encoder = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(encoder, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(encoder))
        return try store.perform("import_media", ["name": "Color", "mime_type": "image/png", "data": (bytes as Data).base64EncodedString()])["media_id"] as! String
    }

    @MainActor static func verify(_ output: StudioOutput, expected: Pixel) throws {
        let view = LiveProgramView(output: output, animate: false).environment(\.capturesDeskMedia, true).frame(width: 320, height: 180)
        let still = ImageRenderer(content: view).cgImage!
        let bitmap = NSBitmapImageRep(cgImage: still)
        let color = bitmap.colorAt(x: 14, y: 14)!.usingColorSpace(.deviceRGB)!
        precondition(matches(expected, red: color.redComponent, green: color.greenComponent), "Audience expected \(expected), rendered \(color)")
        let buffer = try FeedCapture(size: .hd).image(for: output)!
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let offset = 14 * CVPixelBufferGetBytesPerRow(buffer) + 14 * 4
        precondition(matches(expected, red: CGFloat(p[offset + 2]) / 255, green: CGFloat(p[offset + 1]) / 255))
    }

    static func matches(_ pixel: Pixel, red: CGFloat, green: CGFloat) -> Bool {
        switch pixel {
        case .black: return max(red, green) < 0.05
        case .green: return green > 0.8 && green - red > 0.5
        case .red: return red > 0.8 && red - green > 0.5
        }
    }
}
