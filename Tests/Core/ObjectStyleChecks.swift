import Foundation

/// Build with Apple/Core/*.swift. Exercises object styling, shapes, locking, Copy and Paste Style,
/// slide and layout backgrounds, layout media actions, recents and linked text through the same commands chatbots use.
@main
struct ObjectStyleChecks {
    static func check(_ condition: @autoclosure () throws -> Bool, _ detail: String) throws {
        if try !condition() { throw StudioError(detail) }
    }

    @MainActor static func rejects(_ store: StudioStore, _ name: String, _ args: JSONRecord, _ detail: String) throws {
        do { try store.perform(name, args) } catch { return }
        throw StudioError(detail)
    }

    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session.json")
        let store = StudioStore(storageURL: url)
        let slide = store.selectedSlide!
        let text = slide.objects.first { $0.elementKind == .text }!

        // Every option is accepted with its documented type and range, and read back under "style".
        let styled: JSONRecord = [
            "object_id": text.id, "fill_style": "linear", "fill_color": "#112233", "fill_color_2": "#445566", "fill_angle": 45,
            "stroke_width": 4, "stroke_color": "#FFFFFF", "stroke_style": "dashed", "shadow_enabled": true, "shadow_blur": 20,
            "corner_radius": 24, "feather": 6, "italic": true, "underline": true, "capitalization": "all_caps", "scaling": "text_down",
            "line_transform": "replace_line_returns", "line_return_replacement": " | ", "vertical_alignment": "top", "baseline": "superscript",
            "character_spacing": 2, "line_height": 1.2, "paragraph_spacing": 10, "margin_left": 30, "text_background_color": "#000000",
            "text_stroke_width": 3, "text_shadow_enabled": false, "list_style": "number", "scroll_direction": "left", "scroll_speed": 200,
            "linked_text": "presentation_title", "build_delay": 1.5, "exit_animation": "fade", "exit_after": 4
        ]
        try store.perform("edit_slide_object", styled)
        let style = store.selectedSlide!.objects.first { $0.id == text.id }!.style!
        try check(style.text("fill_style") == "linear" && style.number("stroke_width") == 4 && style.flag("italic")
                  && style.text("linked_text") == "presentation_title" && style.number("exit_after") == 4, "Style options were not stored.")
        let service = try store.perform("get_service")
        let encoded = try JSONSerialization.data(withJSONObject: service)
        try check(String(decoding: encoded, as: UTF8.self).contains("\"capitalization\":\"all_caps\""), "get_service should report the style.")

        try rejects(store, "edit_slide_object", ["object_id": text.id, "fill_color": "blue"], "A malformed color was accepted.")
        try rejects(store, "edit_slide_object", ["object_id": text.id, "capitalization": "shout"], "An unknown choice was accepted.")
        try rejects(store, "edit_slide_object", ["object_id": text.id, "stroke_width": 500], "An out-of-range width was accepted.")
        try rejects(store, "edit_slide_object", ["object_id": text.id, "reset_style": ["sparkle"]], "An unknown reset name was accepted.")
        try store.perform("edit_slide_object", ["object_id": text.id, "reset_style": ["feather"], "fill_color": ""])
        let reset = store.selectedSlide!.objects.first { $0.id == text.id }!.style!
        try check(reset.number("feather") == nil && reset.text("fill_color") == nil && reset.number("stroke_width") == 4, "Reset cleared the wrong options.")

        // Locked objects stay put until the same change unlocks them.
        try store.perform("edit_slide_object", ["object_id": text.id, "locked": true])
        try rejects(store, "edit_slide_object", ["object_id": text.id, "x": 0.2], "A locked object moved.")
        try rejects(store, "move_slide_objects", ["slide_id": slide.id, "object_ids": [text.id], "dx": 0.1, "dy": 0], "A locked object was dragged.")
        try store.perform("edit_slide_object", ["object_id": text.id, "locked": false, "x": 0.4])
        try check(store.selectedSlide!.objects.first { $0.id == text.id }!.x == 0.4, "Unlocking and moving in one change failed.")

        // Every shape can be inserted, and resizing one side keeps proportions when asked.
        for kind in SlideElementKind.allCases where kind.isShape {
            var fields: JSONRecord = ["slide_id": slide.id, "kind": kind.rawValue]
            if kind == .path { fields["path_points"] = [["x": 0, "y": 0], ["x": 1, "y": 1]] }
            if kind == .polygon || kind == .star { fields["polygon_sides"] = 6 }
            try store.perform("insert_slide_object", fields)
        }
        let star = try store.perform("insert_slide_object", ["slide_id": slide.id, "kind": "star", "keep_proportions": true])["object_id"] as! String
        try store.perform("edit_slide_object", ["object_id": star, "width": 0.64])
        let grown = store.selectedSlide!.objects.first { $0.id == star }!
        try check(abs(grown.boxHeight - 0.64) < 0.0001, "Keep proportions did not resize the height.")
        try store.perform("edit_slide_object", ["object_id": star, "width": 0.2, "align_to_canvas": "right"])
        let aligned = store.selectedSlide!.objects.first { $0.id == star }!
        try check(abs(aligned.x - 0.9) < 0.0001 && aligned.y == grown.y, "Align should use the new width and keep the other coordinate.")
        try rejects(store, "edit_slide_object", ["object_id": star, "x": 0.4, "align_to_canvas": "left"], "Conflicting horizontal positions were accepted.")

        // Copy Style and Paste Style work between slides and layouts, keeping words and position.
        try store.perform("edit_slide_object", ["object_id": text.id, "color": "#abcdef", "font_size": 42, "weight": "bold", "opacity": 0.75, "animation": "fade", "duration": 0.9])
        try store.perform("copy_object_style", ["object_id": text.id])
        let copied = try store.perform("get_copied_object_style")
        try check(copied["color"] as? String == "#abcdef" && copied["font_size"] as? Double == 42 && copied["weight"] as? String == "bold"
                  && copied["opacity"] as? Double == 0.75 && copied["animation"] as? String == "fade" && copied["duration"] as? Double == 0.9,
                  "The style clipboard must report copied formatting alongside the extended style.")
        let layout = try store.perform("create_presentation_theme", ["name": "Styled", "copy_theme_id": "theme-centered"])["theme_id"] as! String
        let element = store.presentationThemes.first { $0.id == layout }!.elements[0]
        try store.perform("paste_object_style", ["theme_id": layout, "element_id": element.id])
        let pasted = store.presentationThemes.first { $0.id == layout }!.elements[0]
        try check(pasted.style?.text("capitalization") == "all_caps" && pasted.text == element.text && pasted.x == element.x,
                  "Paste Style should copy formatting and keep the layout object's words and position.")
        try rejects(store, "paste_object_style", ["object_id": text.id, "theme_id": layout], "Two targets were accepted.")
        try rejects(store, "copy_object_style", ["object_id": text.id, "element_id": element.id], "An ambiguous clipboard target was accepted.")
        try store.perform("edit_theme_element", ["theme_id": layout, "element_id": element.id, "height": 0.4, "align_to_canvas": "bottom", "locked": true])
        let readLayout = try store.perform("get_presentation_theme", ["theme_id": layout])
        let readObject = (readLayout["elements"] as? [JSONRecord])?.first { $0["id"] as? String == element.id }
        try check(readObject?["y"] as? Double == 0.8, "Theme object alignment should be directly readable.")
        try rejects(store, "edit_theme_element", ["theme_id": layout, "element_id": element.id, "align_to_canvas": "top"], "A locked layout object was aligned.")
        let plain = try store.perform("insert_slide_object", ["slide_id": slide.id, "kind": "text"])["object_id"] as! String
        try store.perform("copy_object_style", ["object_id": plain])
        try store.perform("paste_object_style", ["theme_id": layout, "element_id": element.id])
        try check(store.selectedThemeElement?.isLocked == true, "Pasting the default style should preserve the destination lock.")

        // Slide and layout backgrounds, media actions and recents.
        try store.perform("edit_slide", ["slide_id": slide.id, "background_color": "#203040", "background_opacity": 0.5])
        try check(store.selectedSlide!.backgroundColor == "#203040", "The slide background color was not stored.")
        try rejects(store, "edit_slide", ["slide_id": slide.id, "background_color": "navy"], "A malformed background color was accepted.")
        try store.perform("update_presentation_theme", ["theme_id": layout, "background_color": "#000000", "media_action": "theme:ocean"])
        try store.perform("set_theme_options", ["apply_media_actions": false])
        let mediaBefore = store.selectedSlide!.backgroundMediaID
        try store.perform("apply_presentation_theme", ["theme_id": layout, "slide_id": slide.id])
        try check(store.selectedSlide!.backgroundColor == "#000000" && store.selectedSlide!.backgroundMediaID == mediaBefore
                  && store.selectedSlide!.theme == slide.theme, "With media actions off, only the formatting should change.")
        try store.perform("apply_presentation_theme", ["theme_id": layout, "slide_id": slide.id, "apply_media": true])
        try check(store.selectedSlide!.theme == .ocean && store.selectedSlide!.triggersTheme == true, "The media action did not apply.")
        try store.perform("apply_presentation_theme", ["theme_id": "theme-lower-third", "slide_id": slide.id])
        let themes = try store.perform("list_presentation_themes")
        try check(themes["recent_theme_ids"] as? [String] == ["theme-lower-third", layout] && themes["apply_media_actions"] as? Bool == false,
                  "Recents or the media action option were reported wrongly.")
        try store.perform("set_theme_options", ["clear_recents": true, "apply_media_actions": true])
        try check(store.recentPresentationThemes.isEmpty, "Recents were not cleared.")
        try rejects(store, "update_presentation_theme", ["theme_id": layout, "media_action": "theme:sparkle"], "An unknown design was accepted.")

        // Linked text is filled in when the slide is taken; the draft keeps its words.
        let linked = try store.perform("insert_slide_object", ["slide_id": slide.id, "kind": "text", "text": "Title goes here",
                                                               "linked_text": "presentation_title"])["object_id"] as! String
        try store.perform("show_slide", ["output_id": store.outputs[0].id, "slide_id": slide.id])
        let shown = store.outputs[0].live!.slide.objects.first { $0.id == linked }!
        try check(shown.text == store.selectedItem!.title && store.selectedSlide!.objects.first { $0.id == linked }!.text == "Title goes here",
                  "Linked text should show the presentation title live and keep the draft's words.")

        let reopened = StudioStore(storageURL: url)
        try check(reopened.recoveryMessage == nil && reopened.service == store.service && reopened.presentationThemes == store.presentationThemes,
                  "Styles, backgrounds and media actions did not survive restart.")
        print("Object styles, shapes, locking, proportions, style clipboard, backgrounds, media actions, recents and linked text passed.")
    }
}
