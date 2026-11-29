import SwiftUI

@main
struct AudienceRenderChecks {
    @MainActor static func main() throws {
        let store = StudioStore(storageURL: nil)
        let slide = store.selectedSlide!
        let id = slide.objects[0].id
        _ = try store.perform("edit_slide", ["slide_id": slide.id, "theme": "ink"])
        _ = try store.perform("edit_text", ["object_id": id, "text": "A", "color": "#FF0000",
                                             "x": 0.25, "y": 0.5, "font_size": 200.0])
        _ = try store.perform("show_slide", ["slide_id": slide.id, "output_id": "main"])
        _ = try store.perform("show_slide", ["slide_id": slide.id, "output_id": "stage", "background_only": true])
        let original = try redBounds(store, output: "main")
        precondition(original.count > 200 && (90...150).contains(original.midpoint))
        let blank = try redBounds(store, output: "stage")
        precondition(blank.count == 0)
        _ = try store.perform("edit_text", ["object_id": id, "x": 0.75])
        let held = try redBounds(store, output: "main")
        precondition(held.midpoint == original.midpoint)
        _ = try store.perform("show_slide", ["slide_id": slide.id, "output_id": "main"])
        let moved = try redBounds(store, output: "main")
        precondition(moved.midpoint - original.midpoint > 230)
        print("Rendered independent audience pixels, precise movement and draft/live isolation.")
    }

    @MainActor static func redBounds(_ store: StudioStore, output: String) throws -> (count: Int, midpoint: Int) {
        let renderer = ImageRenderer(content: AudienceView(store: store, outputID: output).frame(width: 480, height: 270))
        guard let image = renderer.cgImage, let context = CGContext(data: nil, width: 480, height: 270,
              bitsPerComponent: 8, bytesPerRow: 480 * 4, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw StudioError("Could not render the audience surface.")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 480, height: 270))
        var count = 0, minX = 480, maxX = 0
        for y in 0..<270 {
            for x in 0..<480 {
                let i = (y * 480 + x) * 4
                if data[i] > 180 && data[i+1] < 70 && data[i+2] < 70 {
                    count += 1
                    minX = min(x, minX)
                    maxX = max(x, maxX)
                }
            }
        }
        return (count, (minX + maxX) / 2)
    }
}
