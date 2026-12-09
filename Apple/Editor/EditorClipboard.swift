import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The system clipboard only receives a typed, portable Screens slide when an operator explicitly copies it.
@MainActor
enum EditorClipboard {
    static let contentType = UTType(exportedAs: "com.churchsimply.screens.slide-clip", conformingTo: .json)

    static func register(in store: StudioStore) {
        store.registerNativeTool(name: "copy_slide_to_clipboard",
                                 description: "Put a complete slide and its assets on the system clipboard for pasting into another Screens presentation.",
                                 inputs: CommandField.structure([PresentationCommands.slideID]),
                                 outputSchema: PresentationCommands.ack) { [weak store] args in
            guard let store else { throw StudioError("Open Screens to copy a slide.") }
            let data = try encoded(slideID: args["slide_id"] as? String ?? "", store: store)
            #if os(macOS)
            let board = ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
                ? NSPasteboard(name: .init("com.churchsimply.screens.editor-test")) : NSPasteboard.general
            board.clearContents()
            guard board.setData(data, forType: .init(contentType.identifier)) else { throw StudioError("The slide could not be copied.") }
            #else
            let board = namedPasteboard()
            board.setData(data, forPasteboardType: contentType.identifier)
            #endif
            return ["ok": true]
        }
        store.registerNativeTool(name: "paste_slide_from_clipboard",
                                 description: "Paste a Screens slide from the system clipboard after the given slide or at the end of the destination presentation. Other types of clipboard content are ignored.",
                                 inputs: CommandField.structure(PresentationCommands.pasteTarget),
                                 outputSchema: PresentationCommands.draftResult) { [weak store] args in
            guard let store else { throw StudioError("Open Screens to paste a slide.") }
            #if os(macOS)
            let board = ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
                ? NSPasteboard(name: .init("com.churchsimply.screens.editor-test")) : NSPasteboard.general
            let data = board.data(forType: .init(contentType.identifier))
            #else
            let data = namedPasteboard().data(forPasteboardType: contentType.identifier)
            #endif
            guard let data else { throw StudioError("Copy a Screens slide before using Paste Slide.") }
            return try paste(data: data, target: args, store: store)
        }
    }

    static func encoded(slideID: String, store: StudioStore) throws -> Data {
        let exported = try store.perform("export_slide_clip", ["slide_id": slideID])
        guard let clip = exported["clip"] else { throw StudioError("The slide could not be copied.") }
        return try JSONSerialization.data(withJSONObject: clip)
    }

    @discardableResult
    static func paste(data: Data, target: JSONRecord, store: StudioStore) throws -> JSONRecord {
        guard let clip = try JSONSerialization.jsonObject(with: data) as? JSONRecord else {
            throw StudioError("The clipboard does not contain a valid Screens slide.")
        }
        var args = target
        args["clip"] = clip
        return try store.perform("paste_slide_clip", args)
    }

    #if os(iOS)
    private static func namedPasteboard() -> UIPasteboard {
        if ProcessInfo.processInfo.arguments.contains("--screens-ui-test"),
           let test = UIPasteboard(name: .init("com.churchsimply.screens.editor-test"), create: true) { return test }
        return .general
    }
    #endif
}

/// Standard ⌘C and ⌘V apply only when a filmstrip cue has keyboard focus. Native text fields keep their normal editing shortcuts.
extension View {
    @ViewBuilder
    func slideCopyPaste(store: StudioStore, item: ServiceItem, slide: StudioSlide, report: @escaping (String) -> Void) -> some View {
        #if os(macOS)
        self.onCopyCommand {
            do {
                let data = try EditorClipboard.encoded(slideID: slide.id, store: store)
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: EditorClipboard.contentType.identifier, visibility: .all) { completion in
                    completion(data, nil)
                    return nil
                }
                return [provider]
            } catch { report(error.localizedDescription); return [] }
        }
        .onPasteCommand(of: [EditorClipboard.contentType]) { providers in
            guard let provider = providers.first else { return }
            provider.loadDataRepresentation(forTypeIdentifier: EditorClipboard.contentType.identifier) { data, error in
                Task { @MainActor in
                    guard let data else { report(error?.localizedDescription ?? "This slide could not be pasted."); return }
                    do { try EditorClipboard.paste(data: data, target: ["item_id": item.id, "after_slide_id": slide.id], store: store) }
                    catch { report(error.localizedDescription) }
                }
            }
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
struct EditorSlideCommands: Commands {
    enum CanvasMenuTitle: String, CaseIterable {
        case grid = "Show Grid"
        case snap = "Snap to Grid"
        case guides = "Show Alignment Guides"
        case centers = "Line Up Centers"
        case edges = "Line Up Edges"
        case spacing = "Show Equal Spacing"
        case sizes = "Show Matching Sizes"
        case slideGuides = "Show Slide Guides"
        case themeGuides = "Show Theme Guides"
        case rulers = "Show Rulers"
        case zoomIn = "Zoom In"
        case zoomOut = "Zoom Out"
        case actualSize = "Actual Size"
        case fitSlide = "Fit Slide"
        case arrange = "Arrange"
        case front = "Bring to Front"
        case forward = "Bring Forward"
        case backward = "Send Backward"
        case back = "Send to Back"
        case alignObjects = "Align Objects"
        case alignLeft = "Left", alignCenter = "Center", alignRight = "Right", alignTop = "Top", alignMiddle = "Middle", alignBottom = "Bottom"
        case flipHorizontal = "Flip Horizontally"
        case flipVertical = "Flip Vertically"
        case lock = "Lock"
        case unlock = "Unlock"
        case unlockAll = "Unlock All"
    }

    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var canvas = EditorCanvasOptions.shared
    @ObservedObject private var editorSelection = EditorWorkspaceState.shared

    @ObservedObject private var flow = FlowEditorState.shared

    /// Whether words are selected in the slide editor's Text field or in the Flow Editor, for the text styles in the
    /// Edit menu.
    private var wordsSelected: Bool {
        if flow.selectedWords(in: store) != nil { return true }
        guard navigation.destination == .edit, let slide = store.selectedSlide else { return false }
        let current = editorSelection.selection(in: store)
        return current.textLength > 0 && slide.objects.contains { $0.id == current.objectID && $0.elementKind == .text }
    }

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            // Text styles live in Edit rather than a Format menu of their own: Screens formats little outside the
            // slide editor, which has its own format bar.
            Divider()
            Button("Bold") { execute("format_selected_words", ["style": "bold"]) }.keyboardShortcut("b", modifiers: .command).disabled(!wordsSelected)
            Button("Italic") { execute("format_selected_words", ["style": "italic"]) }.keyboardShortcut("i", modifiers: .command).disabled(!wordsSelected)
            Button("Underline") { execute("format_selected_words", ["style": "underline"]) }.keyboardShortcut("u", modifiers: .command).disabled(!wordsSelected)
            Button("Strikethrough") { execute("format_selected_words", ["style": "strikethrough"]) }.keyboardShortcut("x", modifiers: [.command, .shift]).disabled(!wordsSelected)
            Button("Clear Formatting") {
                if let words = editorSelection.selectedWords(in: store) {
                    execute("clear_text_formatting", ["object_id": words.object.id, "start": words.start, "length": words.length])
                }
            }.disabled(!wordsSelected)
            if navigation.destination == .edit || navigation.destination == .themes {
                Divider()
                Toggle(CanvasMenuTitle.grid.rawValue, isOn: Binding(get: { canvas.showsGrid }, set: { execute("set_editor_canvas", ["show_grid": $0]) }))
                    .keyboardShortcut("'", modifiers: .command)
                Toggle(CanvasMenuTitle.snap.rawValue, isOn: Binding(get: { canvas.snaps }, set: { execute("set_editor_canvas", ["snap": $0]) }))
                Toggle(CanvasMenuTitle.guides.rawValue, isOn: Binding(get: { canvas.showsGuides }, set: { execute("set_editor_canvas", ["show_guides": $0]) }))
                Toggle(CanvasMenuTitle.centers.rawValue, isOn: Binding(get: { canvas.centerGuides }, set: { execute("set_editor_canvas", ["center_guides": $0]) }))
                    .disabled(!canvas.showsGuides)
                Toggle(CanvasMenuTitle.edges.rawValue, isOn: Binding(get: { canvas.edgeGuides }, set: { execute("set_editor_canvas", ["edge_guides": $0]) }))
                    .disabled(!canvas.showsGuides)
                Toggle(CanvasMenuTitle.spacing.rawValue, isOn: Binding(get: { canvas.spacingGuides }, set: { execute("set_editor_canvas", ["spacing_guides": $0]) }))
                    .disabled(!canvas.showsGuides)
                Toggle(CanvasMenuTitle.sizes.rawValue, isOn: Binding(get: { canvas.sizeGuides }, set: { execute("set_editor_canvas", ["size_guides": $0]) }))
                    .disabled(!canvas.showsGuides)
                if navigation.destination == .themes {
                    Toggle(CanvasMenuTitle.themeGuides.rawValue, isOn: Binding(get: { canvas.showsThemeGuides }, set: { execute("set_editor_canvas", ["show_theme_guides": $0]) }))
                } else {
                    Toggle(CanvasMenuTitle.slideGuides.rawValue, isOn: Binding(get: { canvas.showsSlideGuides }, set: { execute("set_editor_canvas", ["show_slide_guides": $0]) }))
                }
                Toggle(CanvasMenuTitle.rulers.rawValue, isOn: Binding(get: { canvas.showsRulers }, set: { execute("set_editor_canvas", ["show_rulers": $0]) }))
                    .keyboardShortcut("r", modifiers: [.command, .option])
                Divider()
                Button(CanvasMenuTitle.zoomIn.rawValue) { execute("set_editor_canvas", ["zoom_step": "in"]) }.keyboardShortcut("=", modifiers: .command)
                Button(CanvasMenuTitle.zoomOut.rawValue) { execute("set_editor_canvas", ["zoom_step": "out"]) }.keyboardShortcut("-", modifiers: .command)
                Button(CanvasMenuTitle.actualSize.rawValue) { execute("set_editor_canvas", ["zoom": 100]) }.keyboardShortcut("0", modifiers: .command)
                Button(CanvasMenuTitle.fitSlide.rawValue) { execute("set_editor_canvas", ["zoom_fit": true]) }.keyboardShortcut("0", modifiers: [.command, .option])
                Divider()
                arrangeMenu
            }
            if navigation.destination == .edit {
                Divider()
                Button("Copy Slide") { execute("copy_slide_to_clipboard", targetSlide) }
                    .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(store.selectedSlide == nil)
                Button("Paste Slide") {
                    guard let item = store.selectedItem else { return }
                    var target: JSONRecord = ["item_id": item.id]
                    target["after_slide_id"] = store.selectedSlide?.id
                    execute("paste_slide_from_clipboard", target)
                }.keyboardShortcut("v", modifiers: [.command, .shift]).disabled(store.selectedItem == nil)
                Button("Duplicate Slide") { execute("duplicate_slide", targetSlide) }
                    .keyboardShortcut("d", modifiers: [.command, .shift]).disabled(store.selectedSlide == nil)
            }
        }
    }

    // MARK: Arrange, like ProPresenter's Editor › Arrangement menu

    /// The selected object and the canvas it is on, in the slide editor or the theme editor.
    private var arranged: (canvas: JSONRecord, object: SlideObject)? {
        if navigation.destination == .themes {
            guard let theme = store.selectedPresentationTheme, let element = store.selectedThemeElement else { return nil }
            return (["theme_id": theme.id], element)
        }
        guard let slide = store.selectedSlide, let id = editorSelection.selection(in: store).objectID,
              let object = slide.objects.first(where: { $0.id == id }) else { return nil }
        return (["slide_id": slide.id], object)
    }

    private var arrangeMenu: some View {
        let chosen = arranged
        let slide = navigation.destination == .themes ? store.selectedPresentationTheme?.editorSlide : store.selectedSlide
        return Menu(CanvasMenuTitle.arrange.rawValue) {
            Group {
                Button(CanvasMenuTitle.front.rawValue) { order("front") }.keyboardShortcut("]", modifiers: [.command, .shift])
                Button(CanvasMenuTitle.forward.rawValue) { order("forward") }.keyboardShortcut("]", modifiers: .command)
                Button(CanvasMenuTitle.backward.rawValue) { order("backward") }.keyboardShortcut("[", modifiers: .command)
                Button(CanvasMenuTitle.back.rawValue) { order("back") }.keyboardShortcut("[", modifiers: [.command, .shift])
                Divider()
                Menu(CanvasMenuTitle.alignObjects.rawValue) {
                    Button(CanvasMenuTitle.alignLeft.rawValue) { align(.left, together: .alignLeft) }
                    Button(CanvasMenuTitle.alignCenter.rawValue) { align(.center, together: .alignX) }
                    Button(CanvasMenuTitle.alignRight.rawValue) { align(.right, together: .alignRight) }
                    Divider()
                    Button(CanvasMenuTitle.alignTop.rawValue) { align(.top, together: .alignTop) }
                    Button(CanvasMenuTitle.alignMiddle.rawValue) { align(.middle, together: .alignY) }
                    Button(CanvasMenuTitle.alignBottom.rawValue) { align(.bottom, together: .alignBottom) }
                }
                Divider()
                Button(CanvasMenuTitle.flipHorizontal.rawValue) { flip("flip_horizontal") }
                Button(CanvasMenuTitle.flipVertical.rawValue) { flip("flip_vertical") }
                Button(chosen?.object.isLocked == true ? CanvasMenuTitle.unlock.rawValue : CanvasMenuTitle.lock.rawValue) { flip("locked") }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }.disabled(chosen == nil)
            Button(CanvasMenuTitle.unlockAll.rawValue) {
                guard let slide else { return }
                let target = navigation.destination == .themes ? "theme_id" : "slide_id"
                execute("unlock_all_editor_objects", [target: slide.id])
            }.disabled(slide?.objects.contains(where: \.isLocked) != true)
        }
        .disabled(slide == nil)
    }

    private func order(_ order: String) {
        guard let chosen = arranged else { return }
        execute("arrange_editor_object", chosen.canvas.merging(["object_id": chosen.object.id, "order": order]) { _, new in new })
    }

    private func edit(_ object: SlideObject, in canvas: JSONRecord, _ fields: JSONRecord) {
        if let theme = canvas["theme_id"] { execute("edit_theme_element", fields.merging(["theme_id": theme, "element_id": object.id]) { _, new in new }) }
        else { execute("edit_slide_object", fields.merging(["object_id": object.id]) { _, new in new }) }
    }

    private func flip(_ option: String) {
        guard let chosen = arranged else { return }
        edit(chosen.object, in: chosen.canvas, [option: !chosen.object.styling.flag(option)])
    }

    /// With several objects selected on a slide, their edges or centers line up; one object lines up with the slide.
    private func align(_ edge: SlideAlignment, together mode: ObjectArrangement) {
        let selection = editorSelection.selection(in: store)
        let themeObjects = ThemeSelection.shared.elements(in: store.selectedPresentationTheme)
        if navigation.destination == .themes, let theme = store.selectedPresentationTheme, themeObjects.count >= 2 {
            execute("arrange_theme_elements", ["theme_id": theme.id, "element_ids": themeObjects.sorted(), "mode": mode.rawValue])
        } else if navigation.destination == .edit, let slide = store.selectedSlide, selection.arrangement.count >= 2 {
            execute("arrange_slide_objects", ["slide_id": slide.id, "object_ids": selection.arrangement.sorted(), "mode": mode.rawValue])
        } else if let chosen = arranged {
            edit(chosen.object, in: chosen.canvas, ["align_to_canvas": edge.rawValue])
        }
    }

    private var targetSlide: JSONRecord { ["slide_id": store.selectedSlide?.id ?? ""] }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
#endif
