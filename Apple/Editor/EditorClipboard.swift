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
    static let contentType = UTType(exportedAs: "church.createit.screens.slide-clip", conformingTo: .json)

    static func register(in store: StudioStore) {
        store.registerNativeTool(name: "copy_slide_to_clipboard",
                                 description: "Put a complete slide and its assets on the system clipboard for pasting into another Screens presentation.",
                                 inputs: CommandField.structure([PresentationCommands.slideID]),
                                 outputSchema: PresentationCommands.ack) { [weak store] args in
            guard let store else { throw StudioError("Open Screens to copy a slide.") }
            let data = try encoded(slideID: args["slide_id"] as? String ?? "", store: store)
            #if os(macOS)
            let board = ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
                ? NSPasteboard(name: .init("church.createit.screens.editor-test")) : NSPasteboard.general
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
                ? NSPasteboard(name: .init("church.createit.screens.editor-test")) : NSPasteboard.general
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
           let test = UIPasteboard(name: .init("church.createit.screens.editor-test"), create: true) { return test }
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
    }

    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var canvas = EditorCanvasOptions.shared

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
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

    private var targetSlide: JSONRecord { ["slide_id": store.selectedSlide?.id ?? ""] }
    private func execute(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
#endif
