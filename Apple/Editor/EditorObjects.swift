import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What is selected in the editor that is open, and what can be done with it: copy, cut, paste, duplicate, nudge, group
/// and delete. Slides, themes, stage layouts and overlays all use these, from the keyboard, the right-click menu and the
/// Edit menu.
@MainActor
enum EditorObjects {
    static let contentType = UTType(exportedAs: "com.churchpolished.screens.object-clip", conformingTo: .json)
    /// How far an arrow key moves the selection, in canvas pixels, alone and with Shift.
    static let step = 1.0, largeStep = 10.0

    /// The slide or layout being edited, as the editor commands name it.
    static func canvas(in store: StudioStore) -> JSONRecord? {
        let navigation = DeskNavigation.shared
        guard navigation.form == nil, navigation.composer == nil, !PenTool.shared.active else { return nil }
        switch navigation.destination {
        case .edit: return store.selectedSlide.map { ["slide_id": $0.id] }
        case .themes: return store.themeEditorPreview ? nil : store.selectedPresentationTheme.map { ["theme_id": $0.id] }
        default: return nil
        }
    }

    static func objects(in store: StudioStore) -> [SlideObject] {
        DeskNavigation.shared.destination == .themes ? store.selectedPresentationTheme?.elements ?? [] : store.selectedSlide?.objects ?? []
    }

    /// The slide or layout being edited and what is selected on it. Nil when nothing is.
    static func selected(in store: StudioStore) -> (target: JSONRecord, ids: [String])? {
        guard let target = canvas(in: store) else { return nil }
        let together: Set<String>, single: String?
        if target["theme_id"] != nil {
            together = ThemeSelection.shared.elements(in: store.selectedPresentationTheme)
            single = store.selectedThemeElement?.id
        } else {
            let selection = EditorWorkspaceState.shared.selection(in: store)
            together = selection.arrangement
            single = selection.objectID
        }
        let ids = together.isEmpty ? [single].compactMap { $0 } : together.sorted()
        return ids.isEmpty ? nil : (target, ids)
    }

    /// The selected objects with the rest of their groups.
    static func selectedObjects(in store: StudioStore) -> [SlideObject] {
        guard let ids = selected(in: store)?.ids else { return [] }
        let all = objects(in: store)
        let groups = Set(all.filter { ids.contains($0.id) }.compactMap(\.groupID))
        return all.filter { ids.contains($0.id) || $0.groupID.map(groups.contains) == true }
    }

    static func select(_ ids: [String], in store: StudioStore) throws {
        guard let target = canvas(in: store) else { throw StudioError("Open the slide, theme, stage layout or overlay editor first.") }
        let chosen = objects(in: store).filter { ids.contains($0.id) }
        guard chosen.count == Set(ids).count else { throw StudioError("Choose objects on the slide or layout being edited.") }
        // One group is selected through any of its objects.
        let oneGroup = chosen.first?.groupID != nil && Set(chosen.map(\.groupID)).count == 1
        let list = oneGroup ? [ids.last].compactMap { $0 } : ids
        if let theme = target["theme_id"] {
            try store.perform("set_theme_editor_selection", ["theme_id": theme, "element_ids": list.count > 1 ? list : [], "primary_element_id": list.last ?? ""])
        } else if list.count > 1 {
            try store.perform("set_slide_editor", ["object_ids": list, "object_id": list.last ?? ""])
        } else {
            try store.perform("set_slide_editor", ["arranging": false, "object_id": list.first ?? ""])
        }
    }

    /// Selects objects a command made, when their slide or layout is the one being edited.
    static func selectIfOpen(_ ids: [String], on target: JSONRecord, in store: StudioStore) throws {
        guard let open = canvas(in: store), open["slide_id"] as? String == target["slide_id"] as? String,
              open["theme_id"] as? String == target["theme_id"] as? String else { return }
        try select(ids, in: store)
    }

    // MARK: Clipboard

    #if os(macOS)
    private static var board: NSPasteboard {
        ProcessInfo.processInfo.arguments.contains("--screens-ui-test") ? NSPasteboard(name: .init("com.churchpolished.screens.editor-test")) : .general
    }
    static var clipboardHasObjects: Bool { board.types?.contains(.init(contentType.identifier)) == true }
    static var clipboardHasSlide: Bool { board.types?.contains(.init(EditorClipboard.contentType.identifier)) == true }
    private static var copied: Data? { board.data(forType: .init(contentType.identifier)) }
    private static func put(_ data: Data) throws {
        board.clearContents()
        guard board.setData(data, forType: .init(contentType.identifier)) else { throw StudioError("The objects could not be copied.") }
    }
    #else
    static var clipboardHasObjects: Bool { UIPasteboard.general.contains(pasteboardTypes: [contentType.identifier]) }
    static var clipboardHasSlide: Bool { UIPasteboard.general.contains(pasteboardTypes: [EditorClipboard.contentType.identifier]) }
    private static var copied: Data? { UIPasteboard.general.data(forPasteboardType: contentType.identifier) }
    private static func put(_ data: Data) throws { UIPasteboard.general.setData(data, forPasteboardType: contentType.identifier) }
    #endif

    private static func chosen(in store: StudioStore) throws -> (target: JSONRecord, ids: [String]) {
        guard let chosen = selected(in: store) else {
            throw StudioError("Open the slide, theme, stage layout or overlay editor and select an object first.")
        }
        CanvasTyping.shared.stop()
        return chosen
    }

    private static func copy(in store: StudioStore) throws -> (target: JSONRecord, ids: [String]) {
        let (target, ids) = try chosen(in: store)
        let exported = try store.perform("export_object_clip", target.merging(["object_ids": ids]) { _, new in new })
        try put(JSONSerialization.data(withJSONObject: exported["clip"] ?? [:]))
        return (target, ids)
    }

    private static func delete(_ ids: [String], on target: JSONRecord, in store: StudioStore) throws -> JSONRecord {
        let result = try store.perform("delete_editor_objects", target.merging(["object_ids": ids]) { _, new in new })
        // Nothing is selected afterward, so pressing Delete again never takes an object nobody chose.
        try select([], in: store)
        return result
    }

    // MARK: Commands

    static func register(in store: StudioStore) {
        let editor = "in the slide, theme, stage layout or overlay editor that is open"
        let ids = CommandField("object_ids", "array", "The objects now selected.", items: ["type": "string"])
        let none = CommandField.structure([])
        let deleted = CommandField.structure([CommandField("deleted", "array", "IDs of the objects deleted.", items: ["type": "string"]),
                                              CommandField("locked", "integer", "How many locked objects were left.")])
        func tool(_ name: String, _ description: String, inputs: JSONRecord? = nil, result: JSONRecord? = nil, readOnly: Bool = false,
                  _ handle: @escaping @MainActor (StudioStore, JSONRecord) throws -> JSONRecord) {
            store.registerNativeTool(name: name, description: description, inputs: inputs ?? none, outputSchema: result ?? CommandField.structure([ids]), readOnly: readOnly) { [weak store] args in
                guard let store else { throw StudioError("The editor is unavailable.") }
                return try handle(store, args)
            }
        }
        let now: @MainActor (StudioStore) -> JSONRecord = { ["object_ids": selected(in: $0)?.ids ?? []] }

        tool("get_selected_objects", "Read what is selected \(editor), and what Paste would paste.", result: CommandField.structure([
            ids, CommandField("slide_id", "string", "The slide being edited.", required: false), CommandField("theme_id", "string", "The layout being edited.", required: false),
            CommandField("can_paste", "boolean", "Copied objects are on the clipboard.")
        ]), readOnly: true) { store, _ in
            now(store).merging(canvas(in: store) ?? [:]) { _, new in new }.merging(["can_paste": clipboardHasObjects]) { _, new in new }
        }
        tool("select_objects", "Select one or more objects \(editor). An empty list selects nothing, as Escape does.",
             inputs: CommandField.structure([CommandField("object_ids", "array", "Objects on the slide or layout being edited.", items: ["type": "string"])])) { store, args in
            try select(args["object_ids"] as? [String] ?? [], in: store)
            return now(store)
        }
        tool("select_all_objects", "Select every visible object \(editor), as Command-A does.") { store, _ in
            CanvasTyping.shared.stop()
            try select(objects(in: store).filter { $0.hidden != true }.map(\.id), in: store)
            return now(store)
        }
        tool("copy_selected_objects", "Copy the objects selected \(editor), as Command-C does, to paste on any slide, theme, stage layout or overlay. Without the clipboard, use export_object_clip.") { store, _ in
            _ = try copy(in: store)
            return now(store)
        }
        tool("cut_selected_objects", "Copy the objects selected \(editor) and delete them, as Command-X does. Locked objects are copied and stay.", result: deleted) { store, _ in
            let (target, chosen) = try copy(in: store)
            return try delete(chosen, on: target, in: store)
        }
        tool("paste_objects", "Paste copied objects \(editor) and select them, as Command-V does. They keep their places, and move over a little when a copy would cover the original. Without the clipboard, use paste_object_clip.") { store, _ in
            guard let target = canvas(in: store) else { throw StudioError("Open the slide, theme, stage layout or overlay editor first.") }
            guard let data = copied, let clip = try JSONSerialization.jsonObject(with: data) as? JSONRecord else { throw StudioError("Copy an object before pasting.") }
            CanvasTyping.shared.stop()
            let made = try store.perform("paste_object_clip", target.merging(["clip": clip]) { _, new in new })
            try select(made["object_ids"] as? [String] ?? [], in: store)
            return now(store)
        }
        tool("duplicate_selected_objects", "Make copies of the objects selected \(editor) and select the copies, as Edit › Duplicate Objects does. To say where they land, use duplicate_editor_objects.") { store, _ in
            let (target, chosen) = try chosen(in: store)
            let made = try store.perform("duplicate_editor_objects", target.merging(["object_ids": chosen]) { _, new in new })
            try select(made["object_ids"] as? [String] ?? [], in: store)
            return now(store)
        }
        tool("delete_selected_objects", "Delete the objects selected \(editor), as pressing Delete does. Locked objects stay. One undo brings them all back. To delete objects without selecting them, use delete_editor_objects.", result: deleted) { store, _ in
            let (target, chosen) = try chosen(in: store)
            return try delete(chosen, on: target, in: store)
        }
        tool("nudge_selected_objects", "Move the objects selected \(editor) a little, as the arrow keys do: 1 pixel of the canvas, or 10 with Shift. Nudges close together are one undo step.", inputs: CommandField.structure([
            CommandField("direction", "string", "Which way.", choices: ["left", "right", "up", "down"]),
            CommandField("pixels", "number", "How far, in canvas pixels. Default 1.", required: false, min: 0.1, max: 2000)
        ])) { store, args in
            guard let (target, chosen) = selected(in: store) else { throw StudioError("Select an object to move.") }
            let distance = (args["pixels"] as? NSNumber)?.doubleValue ?? step
            var dx = 0.0, dy = 0.0
            switch args["direction"] as? String {
            case "left": dx = -distance
            case "right": dx = distance
            case "up": dy = -distance
            default: dy = distance
            }
            let theme = target["theme_id"] != nil
            try store.perform(theme ? "move_theme_elements" : "move_slide_objects",
                              target.merging([theme ? "element_ids" : "object_ids": chosen, "dx": dx / CanvasAlignment.width, "dy": dy / CanvasAlignment.height]) { _, new in new },
                              inRun: "nudge " + chosen.joined(separator: " "))
            return now(store)
        }
        tool("group_selected_objects", "Group the objects selected \(editor) so they are selected, moved, copied and deleted together, as Edit › Group does.") { store, _ in
            let (target, chosen) = try chosen(in: store)
            let theme = target["theme_id"] != nil
            try store.perform(theme ? "group_theme_elements" : "group_slide_objects", target.merging([theme ? "element_ids" : "object_ids": chosen]) { _, new in new })
            try select(chosen, in: store)
            return now(store)
        }
        tool("ungroup_selected_objects", "Release the groups selected \(editor), as Edit › Ungroup does. The objects stay where they are and stay selected.") { store, _ in
            let (target, chosen) = try chosen(in: store)
            let members = selectedObjects(in: store)
            guard members.contains(where: { $0.groupID != nil }) else { throw StudioError("Select a group to ungroup.") }
            let theme = target["theme_id"] != nil
            try store.perform(theme ? "ungroup_theme_elements" : "ungroup_slide_objects", target.merging([theme ? "element_ids" : "object_ids": chosen]) { _, new in new })
            try select(members.map(\.id), in: store)
            return now(store)
        }
    }

    /// Shows why nothing happened, where the open editor shows its messages.
    static func report(_ error: Error) {
        if DeskNavigation.shared.destination == .edit { EditorWorkspaceState.shared.message = error.localizedDescription }
        else { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// The right-click menu of an object on the canvas. On an object that is part of the selection it works on all of it.
struct EditorObjectMenu: View {
    @ObservedObject var store: StudioStore
    let object: SlideObject
    let target: JSONRecord

    var body: some View {
        let chosen = members
        if chosen.count == 1, CanvasTyping.canType(in: object) {
            Button { act("start_canvas_typing", ["object_id": object.id]) } label: { MenuPictureLabel("Edit text", systemImage: "character.cursor.ibeam") }
            Divider()
        }
        Button { act("cut_selected_objects") } label: { MenuPictureLabel("Cut", systemImage: "scissors") }.disabled(chosen.allSatisfy(\.isLocked))
        Button { act("copy_selected_objects") } label: { MenuPictureLabel("Copy", systemImage: "doc.on.doc") }
        Button { act("paste_objects") } label: { MenuPictureLabel("Paste", systemImage: "doc.on.clipboard") }.disabled(!EditorObjects.clipboardHasObjects)
        Button { act("duplicate_selected_objects") } label: { MenuPictureLabel("Duplicate", systemImage: "plus.square.on.square") }
        Divider()
        order("Bring to front", "front", "square.3.layers.3d.top.filled")
        order("Bring forward", "forward", "square.2.layers.3d.top.filled")
        order("Send backward", "backward", "square.2.layers.3d.bottom.filled")
        order("Send to back", "back", "square.3.layers.3d.bottom.filled")
        Divider()
        Button { act("group_selected_objects") } label: { MenuPictureLabel("Group", systemImage: "square.on.square.squareshape.controlhandles") }
            .disabled(chosen.count < 2 || Set(chosen.map(\.groupID)).count == 1 && object.groupID != nil)
        Button { act("ungroup_selected_objects") } label: { MenuPictureLabel("Ungroup", systemImage: "square.on.square.dashed") }
            .disabled(!chosen.contains { $0.groupID != nil })
        Button {
            let theme = target["theme_id"] != nil
            act(theme ? "edit_theme_element" : "edit_slide_object", (theme ? target : [:]).merging([theme ? "element_id" : "object_id": object.id, "locked": !object.isLocked]) { _, new in new })
        } label: { MenuPictureLabel(object.isLocked ? "Unlock" : "Lock", systemImage: object.isLocked ? "lock.open" : "lock") }
        Divider()
        Button(role: .destructive) { act("delete_selected_objects") } label: { MenuPictureLabel("Delete", systemImage: "trash") }.disabled(chosen.allSatisfy(\.isLocked))
    }

    /// The whole selection when this object is part of it, or else this object and its group.
    private var members: [SlideObject] {
        let selection = EditorObjects.selectedObjects(in: store)
        if selection.contains(where: { $0.id == object.id }) { return selection }
        return EditorObjects.objects(in: store).filter { $0.id == object.id || $0.groupID != nil && $0.groupID == object.groupID }
    }

    private func order(_ title: String, _ order: String, _ symbol: String) -> some View {
        Button { act("arrange_editor_object", target.merging(["object_id": object.id, "order": order]) { _, new in new }) } label: { MenuPictureLabel(title, systemImage: symbol) }
    }

    /// Selects what was clicked, as a click does, then runs the command.
    private func act(_ name: String, _ args: JSONRecord = [:]) {
        do {
            if !EditorObjects.selectedObjects(in: store).contains(where: { $0.id == object.id }) { try store.perform("select_objects", ["object_ids": [object.id]]) }
            try store.perform(name, args)
        } catch { EditorObjects.report(error) }
    }
}
