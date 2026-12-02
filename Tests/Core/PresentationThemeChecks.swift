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
        try checkThemeHistory()
        try checkThemeArtwork(store)
        try checkGalleries(at: directory.appendingPathComponent("legacy-session.json"))
        print("Theme galleries, migration, Look assignments, formatting, undo, export, artwork and persistence passed.")
    }

    @MainActor static func checkThemeHistory() throws {
        let store = StudioStore(storageURL: nil)
        let id = try store.perform("create_presentation_theme", ["name": "History", "copy_theme_id": "theme-lower-third"])["theme_id"] as! String
        let layout = store.selectedPresentationTheme!
        let presets = try store.perform("list_editor_shape_presets")["presets"] as! [JSONRecord]
        let rounded = presets.first { $0["name"] as? String == "Rounded rectangle" }!["fields"] as! JSONRecord
        try check(rounded["corner_radius"] as? Int == 40 && rounded["kind"] as? String == "rectangle", "The Shape menu’s rounded rectangle recipe is missing.")
        let ids = layout.elements.map(\.id)
        try store.perform("set_output_look", ["output_id": "stage", "theme_id": id])
        let blocked = try store.perform("get_edit_history")
        try check(blocked["can_undo"] as? Bool == false && blocked["undo_blocked_reason"] != nil, "History offered to remove a theme assigned to a display.")
        var rejected = false
        do { try store.perform("undo") } catch { rejected = true }
        try check(rejected && store.selectedPresentationTheme == layout, "Undo removed an assigned layout.")
        try store.perform("move_theme_elements", ["theme_id": id, "element_ids": ids, "dx": 0.1, "dy": -0.2])
        let moved = store.selectedPresentationTheme!
        try check(moved != layout && moved.elements.allSatisfy { abs($0.x - 0.6) < 1e-9 }, "The multi-object drag missed theme objects.")
        try store.perform("select_slide", ["slide_id": store.service.items.flatMap(\.slides).last!.id])
        let selectedSlide = store.selectedSlide
        try store.perform("undo")
        try check(store.selectedPresentationTheme == layout && store.selectedSlide == selectedSlide, "Theme undo rewound the service selection or restored only part of the drag.")
        try store.perform("redo")
        try check(store.selectedPresentationTheme == moved, "Redo missed part of a multi-object theme drag.")
        try store.perform("edit_theme_element", ["theme_id": id, "element_id": ids[0], "z": 0])
        try store.perform("reorder_theme_element", ["theme_id": id, "element_id": ids[0], "to_index": 1])
        let stacked = store.selectedPresentationTheme!
        try check(stacked.elements.map(\.id) == ids && stacked.elements.sorted { $0.z < $1.z }.last?.id == ids[0], "Changing visual depth moved a theme slot or skipped a tied neighbor.")
    }

    @MainActor static func checkGalleries(at url: URL) throws {
        let original = StudioStore(storageURL: url)
        let layoutID = try original.perform("create_presentation_theme", ["name": "Sunday lower third", "copy_theme_id": "theme-lower-third"])["theme_id"] as! String
        try original.perform("set_output_look", ["output_id": "stage", "theme_id": layoutID])
        try original.perform("set_output_theme_override", ["output_id": "stage", "kind": "song", "mode": "theme", "theme_id": layoutID])
        try original.perform("save_look_preset", ["name": "Sunday"])
        // Reproduce the exact absence of the gallery fields in files written by earlier releases.
        var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! JSONRecord
        legacy.removeValue(forKey: "themeGalleryLibrary")
        legacy.removeValue(forKey: "selectedThemeGalleryID")
        legacy["presentationThemeLibrary"] = (legacy["presentationThemeLibrary"] as! [JSONRecord]).map { $0.filter { $0.key != "galleryID" } }
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)

        let store = StudioStore(storageURL: url)
        let general = PresentationThemeGallery.defaultID
        try check(store.recoveryMessage == nil && store.presentationThemes(in: general).map(\.id) == original.presentationThemes.map(\.id),
                  "Loading an older theme library should preserve all layout IDs in General.")
        try store.perform("show_slide", ["output_id": "stage", "slide_id": store.selectedSlide!.id])
        let outputs = store.outputs
        let looks = store.lookPresets
        let galleryID = try store.perform("create_theme_gallery", ["name": "Sunday Worship"])["gallery_id"] as! String
        try check(store.selectedThemeGalleryID == galleryID && store.presentationThemes(in: galleryID).isEmpty, "A new gallery should open empty.")
        try store.perform("move_presentation_theme", ["theme_id": layoutID, "gallery_id": galleryID])
        try store.perform("rename_theme_gallery", ["gallery_id": galleryID, "name": "Weekend"])
        try store.perform("move_theme_gallery", ["gallery_id": galleryID, "index": 0])
        let filtered = try store.perform("list_presentation_themes", ["gallery_id": galleryID])["themes"] as! [JSONRecord]
        try check(filtered.map { $0["theme_id"] as? String } == [layoutID] && filtered.first?["gallery_id"] as? String == galleryID,
                  "Filtered browsing should report the moved layout and its gallery.")
        try store.perform("open_theme_gallery")
        try store.perform("select_presentation_theme", ["theme_id": layoutID])
        try check(store.selectedThemeGalleryID == galleryID && store.selectedPresentationTheme?.id == layoutID, "Editing by layout ID should open its gallery.")
        let reloaded = StudioStore(storageURL: url)
        try check(reloaded.presentationThemeGalleries.first?.id == galleryID && reloaded.presentationThemeGalleries.first?.name == "Weekend"
                  && reloaded.presentationThemes(in: galleryID).map(\.id) == [layoutID], "Gallery order, name or membership was lost on restart.")
        try store.perform("delete_theme_gallery", ["gallery_id": galleryID])
        try check(store.presentationThemes(in: general).contains { $0.id == layoutID } && store.outputs == outputs && store.lookPresets == looks,
                  "Removing a gallery must preserve its layouts, live content and saved Looks.")
        try check(store.editedThemeGalleryID == general, "The theme editor should fall back to the first gallery.")

        // Deleting a gallery together with its layouts.
        let retired = try store.perform("create_theme_gallery", ["name": "Retired"])["gallery_id"] as! String
        let spare = try store.perform("create_presentation_theme", ["name": "Retired layout", "gallery_id": retired,
                                                                    "copy_theme_id": "theme-centered"])["theme_id"] as! String
        try store.perform("move_presentation_theme", ["theme_id": layoutID, "gallery_id": retired])
        var refused = false
        do { try store.perform("delete_theme_gallery", ["gallery_id": retired, "delete_layouts": true]) } catch { refused = true }
        try check(refused && store.presentationThemes(in: retired).count == 2,
                  "A gallery holding a layout used by a display or saved Look must not be deleted with its layouts.")
        try store.perform("move_presentation_theme", ["theme_id": layoutID, "gallery_id": general])
        let deleted = try store.perform("delete_theme_gallery", ["gallery_id": retired, "delete_layouts": true])
        try check(deleted["deleted_theme_count"] as? Int == 1 && !store.presentationThemes.contains { $0.id == spare }
                  && !store.presentationThemeGalleries.contains { $0.id == retired } && store.outputs == outputs,
                  "Deleting a gallery with its layouts should remove only that gallery's unused layouts.")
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
