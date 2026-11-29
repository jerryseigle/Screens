import AppKit
import CoreVideo
@testable import Screens

/// Render each output through the same capture path that produces a real broadcast frame.
@main
struct DisplayLookRenderChecks {
    private struct Frame {
        var bytes: Data
        var cornerBrightness: Int
        var whiteRows: [Int]
        var greenRows: [Int]

        func verticalCenter(_ rows: [Int]) throws -> Double {
            let total = rows.reduce(0, +)
            guard total > 50 else { throw StudioError("The expected text color was missing from the program frame.") }
            let weighted = rows.enumerated().reduce(0) { $0 + $1.offset * $1.element }
            return Double(weighted) / Double(total * rows.count)
        }
    }

    @MainActor private static func frame(_ capture: FeedCapture, _ output: StudioOutput) throws -> Frame {
        guard let buffer = capture.image(for: output) else { throw StudioError("Capture did not supply a program frame.") }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let pixels = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var white = Array(repeating: 0, count: height)
        var green = white
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * stride + x * 4
                let b = pixels[offset], g = pixels[offset + 1], r = pixels[offset + 2]
                if r > 220 && g > 220 && b > 220 { white[y] += 1 }
                if g > 180 && r < 65 && b < 65 { green[y] += 1 }
            }
        }
        let corner = 16 * stride + 16 * 4
        return Frame(bytes: Data(bytes: pixels, count: stride * height),
                     cornerBrightness: Int(max(pixels[corner], pixels[corner + 1], pixels[corner + 2])),
                     whiteRows: white, greenRows: green)
    }

    @MainActor static func main() throws {
        _ = NSApplication.shared
        let store = StudioStore(storageURL: nil)
        let auditorium = try FeedCapture(size: .hd), livestream = try FeedCapture(size: .hd)
        let song = store.selectedItem!, first = song.slides[0], second = song.slides[1]
        try store.perform("edit_slide", ["slide_id": first.id, "theme": "ember"])
        try store.perform("edit_text", ["object_id": first.objects[0].id, "text": "WORSHIP", "font_size": 96, "typeface": "sans"])
        try store.perform("edit_text", ["object_id": second.objects[0].id, "text": "AMEN", "y": 0.25])
        for channel in ["slide", "media"] {
            try store.perform("set_transition_override", ["scope": "presentation", "target_id": song.id,
                                                         "channel": channel, "kind": "cut", "duration": 0.0])
        }
        let originalService = store.service
        try store.perform("set_output_look", ["output_id": "stage", "visible_layers": ["slide"], "theme_id": "theme-lower-third"])
        try store.perform("take_service_slide", ["slide_id": first.id])
        let house = try frame(auditorium, store.outputs[0])
        let lower = try frame(livestream, store.outputs[1])
        let centeredY = try house.verticalCenter(house.whiteRows)
        let lowerY = try lower.verticalCenter(lower.whiteRows)
        precondition(house.cornerBrightness > 12 && lower.cornerBrightness < 3, "The livestream's media filter did not reach capture.")
        precondition((0.47...0.53).contains(centeredY) && (0.77...0.87).contains(lowerY),
                     "Wrong text positions. Auditorium \(centeredY), lower third \(lowerY).")
        let takeID = store.outputs[1].visibleForeground?.takeID
        try store.perform("edit_theme_element", ["theme_id": "theme-lower-third", "element_id": "lower-third-lyrics",
                                                 "y": 0.25, "color": "#00FF00"])
        let edited = try frame(livestream, store.outputs[1])
        let editedY = try edited.verticalCenter(edited.greenRows)
        precondition((0.21...0.29).contains(editedY) && edited.whiteRows.reduce(0, +) == 0,
                     "The active lower third did not pick up the new position and color. Green center \(editedY).")
        precondition(store.outputs[1].visibleForeground?.takeID == takeID, "A look edit replayed the cue.")
        let unchanged = try frame(auditorium, store.outputs[0])
        precondition(unchanged.bytes == house.bytes, "The independent theme change altered auditorium pixels.")

        try store.perform("set_output_look", ["output_id": "stage", "follows_service": false])
        try store.perform("step_service_playback", ["action": "next_slide"])
        let advanced = try frame(auditorium, store.outputs[0])
        let held = try frame(livestream, store.outputs[1])
        let advancedY = try advanced.verticalCenter(advanced.whiteRows)
        precondition((0.21...0.29).contains(advancedY) && advanced.bytes != house.bytes, "The auditorium failed to follow Next.")
        precondition(held.bytes == edited.bytes, "The independent livestream changed with the service cue.")
        precondition(store.service == originalService, "A display override changed the source presentation.")
        print("Verified broadcast pixels at 1280 × 720. Normalized text centers: auditorium \(centeredY), lower third \(lowerY), edited theme \(editedY), next slide \(advancedY). Independent feed held its pixels.")
    }
}
