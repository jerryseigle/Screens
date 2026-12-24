import AppKit
import SwiftUI
@testable import Screens

/// Double-clicks, types and presses Delete on the real canvas of the slide editor and of the editor for themes, stage
/// layouts and overlays, in a window off screen with a service kept in memory.
/// Run with Scripts/check-canvas-keyboard.sh after building the Mac app.
@main
@MainActor
struct CanvasKeyboardChecks {
    static let size = CGSize(width: 1200, height: 800)
    static var window: NSWindow!
    static let store = ScreensSession.store

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await check() } catch { fail(error.localizedDescription) }
        }
        app.run()
    }

    static func check() async throws {
        try await slides()
        let gallery = try store.perform("create_theme_gallery", ["name": "Check"])["gallery_id"] as! String
        let theme = try store.perform("create_presentation_theme", ["gallery_id": gallery, "name": "Check layout"])["theme_id"] as! String
        try await layout(theme, name: "theme")
        let overlay = try store.perform("create_overlay", ["name": "Check overlay"])["overlay_id"] as! String
        try store.perform("open_overlay_design", ["overlay_id": overlay])
        try await layout(store.selectedPresentationTheme!.id, name: "overlay")
        let stage = try store.perform("create_stage_layout", ["name": "Check stage", "design": "blank"])["layout_id"] as! String
        try await layout(stage, name: "stage")
        print("Verified typing, the editor keys, copying, grouping, turning, new boxes and dropped media on slides, themes, overlays and stage layouts.")
        exit(0)
    }

    // MARK: Slides

    static func slides() async throws {
        let slide = try store.perform("add_slide", ["item_id": "amazing-grace", "label": "Keyboard"])["slide_id"] as! String
        for object in store.selectedSlide!.objects { try store.perform("delete_slide_object", ["object_id": object.id]) }
        func add(_ fields: JSONRecord) throws -> String {
            try store.perform("insert_slide_object", fields.merging(["slide_id": slide]) { _, id in id })["object_id"] as! String
        }
        let text = try add(["kind": "text", "text": "Grace", "x": 0.5, "y": 0.3, "width": 0.6, "height": 0.2])
        let box = try add(["kind": "rectangle", "x": 0.25, "y": 0.75, "width": 0.2, "height": 0.2])
        let round = try add(["kind": "ellipse", "x": 0.75, "y": 0.75, "width": 0.2, "height": 0.2])
        try store.perform("open_workspace_view", ["view": "edit"])
        host(SlideEditorWorkspace(store: store, done: {}, part: .content))
        try await settle(1.5)
        func words() -> String? { store.selectedSlide?.objects.first { $0.id == text }?.text }
        func ids() -> Set<String> { Set(store.selectedSlide?.objects.map(\.id) ?? []) }
        let artboardHeight = size.height - 88 - 208 - 8 - Desk.panelInset
        func at(_ x: Double, _ y: Double) -> CGPoint { point(x, y, in: CGRect(x: 0, y: 0, width: size.width, height: artboardHeight)) }

        picture("slide-before")
        try await click(at(0.5, 0.3), count: 2)
        try await settle(0.6)
        try await expect(CanvasTyping.shared.objectID == text, "Double-clicking a text box starts typing in it.")
        try await expect(window.firstResponder is NSText, "The text box has the keyboard.")
        try await write(" upon")
        try await key("\u{7F}", code: 51)
        try await settle(0.8)
        picture("slide-typing")
        try await expect(words() == "Grace upo", "Typing goes in after the last word, and Delete takes a letter: \(words() ?? "none")")
        try await expect(ids() == [text, box, round], "Delete while typing never deletes an object.")
        try await write("n")
        try await key("\u{1B}", code: 53)
        try await settle(0.3)
        try await expect(CanvasTyping.shared.objectID == nil && words() == "Grace upon", "Escape saves the words and finishes: \(words() ?? "none")")
        picture("slide-after")

        // Words typed a moment before clicking another object are kept, and Delete then acts on that object.
        try await click(at(0.5, 0.3), count: 2)
        try await settle(0.5)
        try await write(" us")
        try await click(at(0.25, 0.75))
        try await settle(0.5)
        try await expect(words() == "Grace upon us", "Clicking elsewhere saves the words: \(words() ?? "none")")
        try await expect(CanvasTyping.shared.objectID == nil && !(window.firstResponder is NSText), "Clicking elsewhere finishes typing.")
        try await key("\u{7F}", code: 51)
        try await expect(ids() == [text, round], "Delete removes the shape that was clicked.")
        try await key("\u{7F}", code: 51)
        try await expect(ids() == [text, round], "Delete again removes nothing, because nothing is selected.")
        try store.perform("undo")
        try await expect(ids() == [text, box, round], "Undo brings it back.")

        // Several at once, in one undo step, leaving a locked one.
        try store.perform("set_slide_editor", ["object_ids": [text, box, round]])
        try store.perform("edit_slide_object", ["object_id": round, "locked": true])
        try await key("\u{F728}", code: 117)
        try await expect(ids() == [round], "Forward Delete removes everything selected except the locked object.")
        try store.perform("undo")
        try await expect(ids() == [text, box, round], "One undo brings them all back.")
        try store.perform("set_slide_editor", ["arranging": false, "object_id": round])
        try await key("\u{7F}", code: 51)
        try await expect(ids().contains(round) && EditorWorkspaceState.shared.message?.contains("locked") == true, "A locked object stays, and the editor says why.")
        try store.perform("edit_slide_object", ["object_id": round, "locked": false])
        try store.perform("group_slide_objects", ["slide_id": slide, "object_ids": [box, round]])
        try store.perform("set_slide_editor", ["object_id": box])
        try await key("\u{7F}", code: 51)
        try await expect(ids() == [text], "Deleting an object in a group takes its group.")

        try await objects("slide", ["slide_id": slide], at: at)

        // A slide in the strip under the canvas keeps Copy and Paste for itself.
        EditorKeys.shared.slideHasKeys = true
        try store.perform("select_objects", ["object_ids": [text]])
        try await key("\u{7F}", code: 51)
        try await expect(ids() == [text], "Delete never takes an object while a slide in the strip has the keyboard.")
        EditorKeys.shared.slideHasKeys = false

        // Away from the editors the key does nothing.
        try store.perform("set_slide_editor", ["object_id": text])
        try store.perform("open_workspace_view", ["view": "run"])
        try await key("\u{7F}", code: 51)
        try await expect(ids() == [text], "Delete does nothing in Run.")
    }

    // MARK: Themes, overlays and stage layouts

    static func layout(_ id: String, name: String) async throws {
        if name == "stage" {
            try store.perform("open_stage_designer", ["layout_id": id])
        } else {
            try store.perform("select_presentation_theme", ["theme_id": id])
            try store.perform("open_workspace_view", ["view": "themes"])
        }
        for element in store.selectedPresentationTheme!.elements { try store.perform("remove_theme_element", ["theme_id": id, "element_id": element.id]) }
        let text = try store.perform("add_theme_element", ["theme_id": id, "kind": "text", "x": 0.5, "y": 0.3, "width": 0.6])["element_id"] as! String
        let box = try store.perform("add_theme_element", ["theme_id": id, "kind": "rectangle", "x": 0.5, "y": 0.75, "width": 0.3, "height": 0.2])["element_id"] as! String
        host(ThemeEditorWorkspace(store: store, done: {}, part: .content))
        try await settle(1.2)
        try await expect(DeskNavigation.shared.destination == .themes && store.selectedPresentationTheme?.id == id, "The \(name) editor is open.")
        func elements() -> [SlideObject] { store.selectedPresentationTheme?.elements ?? [] }
        func at(_ x: Double, _ y: Double) -> CGPoint {
            point(x, y, in: CGRect(x: 12 + 168 + 10, y: 0, width: size.width - 12 - 168 - 10 - 10 - 252 - 12, height: size.height - 38 - 8 - Desk.panelInset))
        }
        try await click(at(0.5, 0.3), count: 2)
        try await settle(0.6)
        try await expect(CanvasTyping.shared.objectID == text, "Double-clicking a text box in the \(name) editor starts typing.")
        try await write("Welcome")
        try await settle(0.8)
        picture(name + "-typing")
        try await expect(elements().first { $0.id == text }?.text == "Welcome", "Typing replaces a new \(name) box's stand-in words: \(elements().first { $0.id == text }?.text ?? "none")")
        try await click(at(0.5, 0.75))
        try await settle(0.4)
        try await expect(store.selectedThemeElement?.id == box, "Clicking the shape in the \(name) editor selects it.")
        try await key("\u{7F}", code: 51)
        try await expect(elements().map(\.id) == [text], "Delete removes the shape from the \(name).")
        try await key("\u{7F}", code: 51)
        try await expect(elements().map(\.id) == [text], "Nothing is selected in the \(name) afterward.")
        try store.perform("undo")
        try await expect(elements().count == 2, "Undo brings back the \(name)'s shape.")
        try store.perform("remove_theme_element", ["theme_id": id, "element_id": box])
        try await objects(name, ["theme_id": id], at: at)
        try await key("a", code: 0, .command)
        try await key("\u{7F}", code: 51)
        try await expect(elements().isEmpty, "Delete removes everything selected in the \(name).")
    }

    // MARK: Every editor

    /// The rest of what the keys and pointer do, the same in every editor. Starts and ends with one text box, near the top.
    static func objects(_ name: String, _ target: JSONRecord, at: (Double, Double) -> CGPoint) async throws {
        func all() -> [SlideObject] { EditorObjects.objects(in: store) }
        func object(_ id: String) -> SlideObject? { all().first { $0.id == id } }
        func chosen() -> Set<String> { Set(EditorObjects.selected(in: store)?.ids ?? []) }
        func with(_ fields: JSONRecord) -> JSONRecord { target.merging(fields) { _, new in new } }
        let theme = target["theme_id"] != nil
        let text = all()[0].id
        func add(_ x: Double, _ y: Double) throws -> String {
            let made = try store.perform(theme ? "add_theme_element" : "insert_slide_object", with(["kind": "rectangle", "x": x, "y": y, "width": 0.12, "height": 0.16]))
            return (made["object_id"] ?? made["element_id"]) as! String
        }
        let left = try add(0.3, 0.7), right = try add(0.6, 0.7)

        // The canvas draws the new shapes before anything is clicked.
        try await settle(0.5)

        // Arrows, with a run of presses in one undo step.
        try await click(at(0.3, 0.7))
        try await expect(chosen() == [left], "Clicking a shape selects it on the \(name).")
        for _ in 0..<3 { try await key("\u{F703}", code: 124) }
        try await key("\u{F701}", code: 125, .shift)
        try await expect(abs((object(left)?.x ?? 0) - 0.3 - 3 / CanvasAlignment.width) < 0.0001 && abs((object(left)?.y ?? 0) - 0.7 - 10 / CanvasAlignment.height) < 0.0001,
                         "Arrows move a \(name) object 1 pixel, and 10 with Shift: \(object(left)?.x ?? 0), \(object(left)?.y ?? 0).")
        try store.perform("undo")
        try await expect(abs((object(left)?.x ?? 0) - 0.3) < 0.0001 && abs((object(left)?.y ?? 0) - 0.7) < 0.0001, "One undo takes back the whole run of arrows on the \(name).")

        // Copy, paste, cut and duplicate.
        try store.perform("select_objects", ["object_ids": [left]])
        try await key("c", code: 8, .command)
        try await key("v", code: 9, .command)
        try await expect(all().count == 4 && chosen().count == 1 && chosen() != [left], "Command-C and Command-V add a copy to the \(name) and select it.")
        try await expect(chosen().first.flatMap(object).map { abs($0.x - 0.325) < 0.001 } == true, "A pasted copy doesn't hide the original on the \(name).")
        try await key("x", code: 7, .command)
        try await expect(all().count == 3 && chosen().isEmpty, "Command-X takes the copy off the \(name).")
        try await key("v", code: 9, .command)
        try await expect(all().count == 4, "Command-V puts back what was cut on the \(name).")
        try await key("\u{7F}", code: 51)
        try store.perform("select_objects", ["object_ids": [right]])
        try store.perform("duplicate_selected_objects")
        try await expect(all().count == 4 && chosen().count == 1 && chosen() != [right], "Duplicate selects the copy on the \(name).")
        try await key("\u{7F}", code: 51)

        // Everything, nothing, and groups.
        try await key("a", code: 0, .command)
        try await expect(chosen() == [text, left, right], "Command-A selects everything on the \(name).")
        try await key("\u{1B}", code: 53)
        try await expect(chosen().isEmpty, "Escape selects nothing on the \(name).")
        try store.perform("select_objects", ["object_ids": [left, right]])
        try store.perform("group_selected_objects")
        try await expect(object(left)?.groupID != nil && object(left)?.groupID == object(right)?.groupID, "Group joins the shapes on the \(name).")
        try await click(at(0.6, 0.7))
        try await key("\u{F702}", code: 123, .shift)
        try await expect(abs((object(left)?.x ?? 0) - 0.3 + 10 / CanvasAlignment.width) < 0.0001, "A group moves together on the \(name).")
        try store.perform("undo")
        try store.perform("ungroup_selected_objects")
        try await expect(object(left)?.groupID == nil && object(right)?.groupID == nil && chosen() == [left, right], "Ungroup releases them and keeps them selected on the \(name).")

        // Dragging a copy off, as holding Option does.
        try store.perform("drag_editor_object", with(["object_id": left, "dx": 0.1, "dy": -0.1, "copy": true, "snap": false]))
        try await expect(all().count == 4 && abs((object(left)?.x ?? 0) - 0.3) < 0.0001 && chosen().first.flatMap(object).map { abs($0.x - 0.4) < 0.001 } == true,
                         "Dragging a copy leaves the original on the \(name).")
        try await key("\u{7F}", code: 51)
        try await expect(all().count == 3, "The copy is deleted from the \(name).")

        // The turn handle, dragged a quarter turn to the right.
        try await click(at(0.3, 0.7))
        let middle = at(0.3, 0.7), top = at(0.3, 0.62), reach = middle.y - top.y + 26
        picture(name + "-turn")
        try await drag(from: CGPoint(x: middle.x, y: middle.y - reach), to: CGPoint(x: middle.x + reach, y: middle.y))
        try await expect(object(left)?.angle == 90, "The turn handle turns a shape on the \(name): \(object(left)?.angle ?? 0)°.")
        picture(name + "-turned")
        try store.perform("undo")
        try await expect((object(left)?.angle ?? 0) == 0, "Undo turns it back on the \(name).")

        // Return types in the selected text box.
        try store.perform("select_objects", ["object_ids": [text]])
        try await key("\r", code: 36)
        try await expect(CanvasTyping.shared.objectID == text && window.firstResponder is NSText, "Return starts typing in the \(name)'s text box.")
        try await settle(0.3)
        try await key("\u{1B}", code: 53)
        try await expect(CanvasTyping.shared.objectID == nil, "Escape finishes typing on the \(name).")

        // Double-clicking an empty place.
        let newest = store.changeHistory.first?.date
        try await click(at(0.85, 0.9), count: 2)
        try await expect(all().count == 4 && CanvasTyping.shared.objectID != nil && window.firstResponder is NSText, "Double-clicking an empty place adds a text box to the \(name).")
        try await settle(0.3)
        try await key("\u{1B}", code: 53)
        try await expect(all().count == 3 && store.changeHistory.first?.date == newest, "A new box nobody typed in goes away from the \(name), and from the Undo list.")
        try await click(at(0.85, 0.9), count: 2)
        try await expect(CanvasTyping.shared.objectID != nil && window.firstResponder is NSText, "A second new box is ready on the \(name).")
        try await settle(0.3)
        try await write("Amen")
        try await key("\u{1B}", code: 53)
        try await expect(all().count == 4 && all().contains { $0.text == "Amen" }, "A new box keeps what was typed on the \(name).")
        let amen = all().first { $0.text == "Amen" }!
        try store.perform("delete_editor_objects", with(["object_ids": [amen.id]]))

        // Dropped media.
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let file: JSONRecord = ["name": "Drop.png", "mime_type": "image/png", "data": bitmap.representation(using: .png, properties: [:])!.base64EncodedString()]
        try CanvasMediaDrop.shared.drop([file], x: 0.2, y: 0.3, on: target, in: store)
        if !theme {
            try await expect(CanvasMediaDrop.shared.pending != nil && all().count == 3, "A drop on a slide asks where it goes.")
            try await settle(0.3)
            picture(name + "-drop")
            try await key("\u{1B}", code: 53)
            try await expect(CanvasMediaDrop.shared.pending == nil && all().count == 3, "Escape adds nothing.")
            try CanvasMediaDrop.shared.drop([file], x: 0.2, y: 0.3, on: target, in: store)
            try store.perform("finish_canvas_drop", ["choice": "background"])
            try await expect(store.selectedSlide?.backgroundMediaID != nil && all().count == 3, "Background sets the slide's background.")
            try store.perform("undo")
            try CanvasMediaDrop.shared.drop([file], x: 0.2, y: 0.3, on: target, in: store)
            try store.perform("finish_canvas_drop", ["choice": "place"])
        }
        try await expect(all().count == 4 && all().contains { $0.elementKind == .image && abs($0.x - 0.2) < 0.001 && abs($0.y - 0.3) < 0.001 }, "Dropped media is placed where it fell on the \(name).")
        // Copied media goes along to another kind of editor.
        try await key("c", code: 8, .command)
        try await expect(EditorObjects.clipboardHasObjects, "An image can be copied from the \(name).")
        try await key("\u{7F}", code: 51)
        try await key("v", code: 9, .command)
        try await expect(all().contains { $0.elementKind == .image }, "An image pastes with its media on the \(name).")
        try await key("\u{7F}", code: 51)
        try store.perform("delete_editor_objects", with(["object_ids": [left, right]]))
        try await expect(all().map(\.id) == [text], "Only the text box is left on the \(name).")
    }

    // MARK: Hands

    static func drag(from: CGPoint, to: CGPoint) async throws {
        func send(_ type: NSEvent.EventType, _ at: CGPoint) async throws {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: at.x, y: size.height - at.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            try await settle(0.03)
        }
        try await send(.leftMouseDown, from)
        for step in 1...6 {
            let part = Double(step) / 6
            try await send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
        }
        try await send(.leftMouseUp, to)
        try await settle(0.3)
    }

    static func host<Content: View>(_ content: Content) {
        window?.orderOut(nil)
        let view = NSHostingView(rootView: content.frame(width: size.width, height: size.height).background(.black).environment(\.colorScheme, .dark))
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: .titled, backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("operator-check")
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
    }

    /// A place on the drawing, in the window, from the zoom the canvas chose to fit its area.
    static func point(_ x: Double, _ y: Double, in area: CGRect) -> CGPoint {
        let ruler: CGFloat = EditorCanvasOptions.shared.showsRulers ? 18 : 0
        let margin: CGFloat = area.width - ruler > 520 ? 32 : 16
        let canvas = CanvasAlignment.canvas
        let width = min(area.width - ruler - margin * 2, (area.height - ruler - 36) * canvas.aspect), height = width / canvas.aspect
        return CGPoint(x: area.minX + ruler + (area.width - ruler - width) / 2 + x * width, y: area.minY + ruler + (area.height - ruler - height) / 2 + y * height)
    }

    static func click(_ at: CGPoint, count: Int = 1) async throws {
        // macOS gives some clicks only to the app in front, as it does when a person clicks.
        if !NSApp.isActive || !window.isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            try await expect(NSApp.isActive && window.isKeyWindow, "The check's window comes to the front. Run one copy at a time.")
        }
        for number in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: at.x, y: size.height - at.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: number, pressure: type == .leftMouseDown ? 1 : 0)!)
                try await Task.sleep(nanoseconds: 15_000_000)
            }
        }
        try await settle(0.5)
    }

    static func write(_ words: String) async throws {
        for letter in words { try await key(String(letter), code: 0) }
    }

    /// Goes through the app as a real key does, so the listeners for hot keys and Delete see it.
    static func key(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: code == 117 ? .function : modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                             isARepeat: false, keyCode: code)!, atStart: false)
        }
        try await settle(0.15)
    }

    static func settle(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// Waits up to three seconds for something to be true, so a busy computer never fails the check.
    static func expect(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String) async throws {
        for _ in 0..<60 {
            if condition() { return }
            try await settle(0.05)
        }
        fail(message())
    }

    static func fail(_ message: String) {
        picture("failed")
        print("FAILED: " + message)
        let chosen = store.selectedSlide?.objects.first { $0.id == EditorWorkspaceState.shared.selection(in: store).objectID }
        print("Chosen on the slide: \(chosen?.elementKind.rawValue ?? "nothing").")
        print("Typing in \(CanvasTyping.shared.objectID ?? "nothing"); the keyboard is with \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing").")
        exit(1)
    }

    static func picture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PICTURES"], let view = window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
    }
}
