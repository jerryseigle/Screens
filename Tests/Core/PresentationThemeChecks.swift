import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Build with Apple/Core/*.swift to exercise themes without touching an operator's service.
@main
struct PresentationThemeChecks {
    static func check(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws {
        if try !condition() { throw StudioError(detail) }
    }

    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session.json")
        let store = StudioStore(storageURL: url)
        let source = store.selectedSlide!
        let lower = "theme-lower-third"
        let preview = try store.perform("preview_presentation_theme", ["theme_id": lower])
        let styled = try StudioJSON.decode(StudioSlide.self, from: preview["slide"]!)
        try check(styled.text == source.text && styled.objects.count == 2, "Theme preview lost lyrics or artwork.")
        try check(store.selectedSlide == source && store.outputs.allSatisfy { $0.live == nil }, "Preview changed the operator's slide or output.")
        let sourceItem = store.service.items.first { $0.id == "announcements" }!
        let multi = sourceItem.slides[0]
        let multiple = PresentationTheme.starters[1].applying(to: multi)
        let words = multiple.objects.filter { $0.elementKind == .text }
        try check(multiple.text == multi.text && Set(words.map(\.y)).count == words.count,
                  "Lower-third overflow stacked distinct text objects over each other.")
        try check(try store.perform("apply_presentation_theme", ["theme_id": lower, "slide_id": source.id])["slide_count"] as? Int == 1, "Apply to slide failed.")
        let once = store.selectedSlide!
        try store.perform("apply_presentation_theme", ["theme_id": lower, "slide_id": source.id])
        try check(store.selectedSlide == once, "Reapplying a theme duplicated its artwork.")
        try store.perform("undo")
        try check(store.selectedSlide == source, "Undo failed to restore the original slide.")
        let created = try store.perform("create_presentation_theme", ["name": "Announcements", "source_slide_id": multi.id])
        let id = created["theme_id"] as! String
        let captured = store.selectedPresentationTheme!
        try check(captured.name == "Announcements" && captured.elements.count == multi.objects.count, "Capturing a slide lost the layout.")
        try check(captured.applying(to: multi).objects.count == multi.objects.count, "A source slide's decorations were duplicated.")
        let slot = captured.elements.first { $0.elementKind == .text }!
        try store.perform("edit_theme_element", ["theme_id": id, "element_id": slot.id, "x": 0.28, "color": "#63AABB"])
        try store.perform("apply_presentation_theme", ["theme_id": id, "item_id": "announcements"])
        try check(store.service.items.first { $0.id == sourceItem.id }!.slides.allSatisfy {
            $0.objects.contains { $0.elementKind == .text && $0.x == 0.28 && $0.color == "#63AABB" }
        }, "Presentation theme was not applied to every slide.")
        let document = try store.perform("export_service")["document"] as! JSONRecord
        let another = StudioStore(storageURL: nil)
        try another.perform("import_service", ["document": document])
        try check(another.service == store.service, "The exported theme formatting did not travel with the slides.")
        let reopened = StudioStore(storageURL: url)
        try check(reopened.recoveryMessage == nil && reopened.presentationThemes == store.presentationThemes, "Custom themes did not survive restart.")
        try store.perform("delete_presentation_theme", ["theme_id": id])
        try check(!store.presentationThemes.contains { $0.id == id } && store.service == reopened.service,
                  "Deleting a theme changed a formatted slide.")
        try checkThemeArtwork(store)
        print("Presentation theme creation, preview, formatting, undo, export, artwork and persistence passed.")
    }

    @MainActor static func checkThemeArtwork(_ store: StudioStore) throws {
        let bytes = NSMutableData()
        let context = CGContext(data: nil, width: 3, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let image = context?.makeImage(),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioError("Could not create the test image.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        try check(CGImageDestinationFinalize(destination), "Could not encode the test image.")
        let asset = try store.perform("import_media", ["name": "Logo", "mime_type": "image/png", "data": (bytes as Data).base64EncodedString()])["media_id"] as! String
        let themeID = try store.perform("create_presentation_theme", ["name": "Livestream logo"])["theme_id"] as! String
        try store.perform("add_theme_element", ["theme_id": themeID, "kind": "image", "media_id": asset])
        try store.perform("new_service", ["title": "Service without its own artwork"])
        let itemID = try store.perform("create_presentation", ["title": "Welcome"])["item_id"] as! String
        let slideID = try store.perform("add_slide", ["item_id": itemID, "label": "Welcome", "text": "Good morning"])["slide_id"] as! String
        try store.perform("show_slide", ["output_id": "main", "slide_id": slideID])
        let projected = store.selectedPresentationTheme!.applying(to: store.outputs[0].live!)
        try check(store.service.media.isEmpty && projected.objectMedia?.map(\.id) == [asset], "A live theme lost its artwork in a different service.")
        try store.perform("apply_presentation_theme", ["theme_id": themeID, "slide_id": slideID])
        try check(store.service.media.map(\.id) == [asset] && store.selectedSlide!.referencedMedia == [asset], "Draft artwork was not bundled into the destination service.")
    }
}
