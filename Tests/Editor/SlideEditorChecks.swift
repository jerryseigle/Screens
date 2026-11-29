import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Compile with Apple/Core and Apple/Rendering to exercise the editor's underlying command and pixel contracts.
@main
struct SlideEditorChecks {
    @MainActor static func main() throws {
        let store = StudioStore(storageURL: nil)
        let selection = try store.perform("add_slide", ["item_id": "amazing-grace", "label": "Editor check", "theme": "ink"])
        guard let slideID = selection["slide_id"] as? String else { throw StudioError("No draft slide was selected.") }
        let rect = try store.perform("insert_slide_object", ["slide_id": slideID, "kind": "rectangle",
                                                           "color": "#F20000", "width": 0.75, "height": 0.65])
        let ellipse = try store.perform("insert_slide_object", ["slide_id": slideID, "kind": "ellipse",
                                                               "color": "#00EC00", "width": 0.32, "height": 0.32])
        let rectID = rect["object_id"] as! String, ellipseID = ellipse["object_id"] as! String
        try store.perform("set_slide_notes", ["slide_id": slideID, "stage_notes": "Hold the final chord.", "chords": "G  C  D"])
        try store.perform("show_slide", ["slide_id": slideID, "output_id": "main"])
        let live = store.outputs[0].live!
        try checkColor(live.slide, channel: 1)
        try store.perform("reorder_slide_object", ["object_id": rectID, "to_index": 1])
        try checkColor(store.selectedSlide!, channel: 0)
        try checkColor(store.outputs[0].live!.slide, channel: 1)
        try store.perform("edit_slide_object", ["object_id": rectID, "hidden": true, "angle": 32.5, "animation": "zoom"])
        try checkColor(store.selectedSlide!, channel: 1)
        try store.perform("undo")
        try checkColor(store.selectedSlide!, channel: 0)
        try store.perform("redo")

        let families = try store.perform("list_font_families", ["query": "Helvetica"])
        precondition(!(families["families"] as? [String] ?? []).isEmpty)
        try store.perform("edit_slide_object", ["object_id": rectID, "x": 0.18])
        try store.perform("arrange_slide_objects", ["slide_id": slideID, "object_ids": [rectID, ellipseID], "mode": "align_x"])
        let aligned = store.selectedSlide!.objects.map(\.x)
        precondition(aligned.count == 2 && aligned[0] == aligned[1])
        try store.perform("undo")
        let duplicate = try store.perform("duplicate_slide", ["slide_id": slideID])
        let copy = store.selectedSlide!
        precondition(copy.id == duplicate["slide_id"] as? String && copy.id != slideID)
        precondition(copy.chords == "G  C  D" && copy.stageNotes == "Hold the final chord.")
        precondition(!copy.objects.contains(where: { $0.id == rectID || $0.id == ellipseID }))
        try store.perform("delete_slide_object", ["object_id": copy.objects[0].id])
        precondition(store.selectedSlide?.objects.count == 1 && store.outputs[0].live == live)
        do {
            try store.perform("set_slide_notes", ["slide_id": "welcome-1", "chords": "G"])
            throw Failure.unexpectedSuccess
        } catch is StudioError {}
        do {
            try store.perform("insert_slide_object", ["slide_id": slideID, "kind": "image", "media_id": "missing"])
            throw Failure.unexpectedSuccess
        } catch is StudioError {}
        let photo = try photoBytes()
        let asset = try store.perform("import_media", ["name": "Blue test image", "mime_type": "image/png", "data": photo.base64EncodedString()])
        let photoID = asset["media_id"] as! String
        try store.perform("insert_slide_object", ["slide_id": copy.id, "kind": "image", "media_id": photoID])
        try store.perform("show_slide", ["slide_id": copy.id, "output_id": "main"])
        let imageCue = store.outputs[0].live!
        precondition(imageCue.objectMedia?.first?.id == photoID)
        try checkColor(imageCue.slide, channel: 2, media: imageCue.objectMedia ?? [])
        let detached = try store.perform("export_service")
        let imported = StudioStore(storageURL: nil)
        try imported.perform("import_service", detached)
        precondition(imported.service == store.service)
        let imageObject = store.selectedSlide!.objects.last!
        let partners = store.selectedSlide!.objects.map(\.id)
        let grouped = try store.perform("group_slide_objects", ["slide_id": copy.id, "object_ids": partners])
        let groupID = grouped["group_id"] as! String
        precondition(store.selectedSlide!.objects.allSatisfy { $0.groupID == groupID })
        let coordinates = store.selectedSlide!.objects.map(\.x)
        try store.perform("move_slide_objects", ["slide_id": copy.id, "object_ids": [imageObject.id], "dx": 0.125, "dy": 0.10])
        for (index, object) in store.selectedSlide!.objects.enumerated() {
            precondition(abs(object.x - coordinates[index] - 0.125) < 0.0001)
        }
        let duplicated = try store.perform("duplicate_slide_objects", ["slide_id": copy.id, "object_ids": [imageObject.id]])
        precondition((duplicated["object_ids"] as? [String])?.count == partners.count)
        let duplicateGroups = Set(store.selectedSlide!.objects.suffix(partners.count).compactMap(\.groupID))
        precondition(duplicateGroups.count == 1 && !duplicateGroups.contains(groupID))
        try store.perform("undo")
        let groupedSlide = store.selectedSlide!
        let payload = try store.perform("export_slide_clip", ["slide_id": groupedSlide.id])["clip"]!
        let destination = StudioStore(storageURL: nil)
        for copyIndex in 0..<2 {
            try destination.perform("paste_slide_clip", ["item_id": "welcome", "after_slide_id": "welcome-1", "clip": payload])
            let pasted = destination.selectedSlide!
            precondition(pasted.id != groupedSlide.id && pasted.objects.count == groupedSlide.objects.count)
            precondition(Set(pasted.objects.map(\.id)).isDisjoint(with: groupedSlide.objects.map(\.id)))
            precondition(pasted.objects[0].groupID != groupID && pasted.objects[0].groupID == pasted.objects[1].groupID)
            precondition(destination.service.media.count == 1 && destination.selectedItem!.slides[1].id == pasted.id)
            precondition(destination.selectedItem!.slides.count == 3 + copyIndex)
        }
        try destination.perform("undo")
        precondition(destination.selectedItem!.slides.count == 3)
        try store.perform("ungroup_slide_objects", ["slide_id": copy.id, "object_ids": [imageObject.id]])
        precondition(store.selectedSlide!.objects.allSatisfy { $0.groupID == nil })
        try store.perform("undo")
        precondition(store.selectedSlide == groupedSlide)
        let snapshot = try store.perform("get_output_state", ["output_id": "main"])
        let encoded = try JSONSerialization.data(withJSONObject: snapshot)
        precondition(!String(decoding: encoded, as: UTF8.self).contains(photo.base64EncodedString()))
        print("Verified editable shapes and image pixels, object order, hide/undo, isolated live snapshots, slide notes, song chords, group moves and undo, multi-object duplication, independently pasted IDs, media deduplication and portable files.")
    }

    enum Failure: Error { case unexpectedSuccess }

    @MainActor private static func checkColor(_ slide: StudioSlide, channel: Int, media: [MediaAsset] = []) throws {
        let view = SlideCanvas(slide: slide).environment(\.slideObjectMedia, media)
            .environment(\.capturesDeskMedia, true).frame(width: 320, height: 180)
        let renderer = ImageRenderer(content: view)
        guard let image = renderer.cgImage,
              let context = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 1280,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { throw StudioError("No rendered slide.") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        let middle = 4 * (90 * 320 + 160)
        guard pixels[middle + channel] > 180 else { throw StudioError("Expected high channel \(channel), found RGB \(pixels[middle]), \(pixels[middle + 1]), \(pixels[middle + 2]).") }
    }

    private static func photoBytes() throws -> Data {
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw StudioError("Could not create test photo.") }
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let bytes = NSMutableData()
        guard let image = context.makeImage(),
              let writer = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw StudioError("Could not encode test photo.") }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw StudioError("Could not finish the test PNG.") }
        return bytes as Data
    }
}
