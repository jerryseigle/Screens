import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The keys that work on the selection in the slide editor and in the editor for themes, stage layouts and overlays:
/// Delete, the arrows, Return, Escape, and Command with A, C, X and V. A field or text box being typed in keeps them all.
@MainActor
final class EditorKeys: ObservableObject {
    static let shared = EditorKeys()

    enum Key: String, CaseIterable {
        case delete, left, right, up, down, largeLeft, largeRight, largeUp, largeDown, type, deselect, selectAll, copy, cut, paste
    }

    /// A slide in the strip under the canvas has the keyboard, so Copy and Paste are for that slide.
    @Published var slideHasKeys = false
    /// How far a held arrow key still has to move the selection, sent a few times a second.
    private var held: (direction: String, pixels: Double)?
    private var sending: Task<Void, Never>?
    #if os(macOS)
    private var monitor: Any?
    #else
    /// A field or text box has the keyboard.
    @Published private(set) var fieldHasKeys = false
    private var watching: [NSObjectProtocol] = []
    #endif

    /// The command a key runs now, or nil when the key isn't for the editor.
    static func command(for key: Key, in store: StudioStore) -> (name: String, args: JSONRecord)? {
        if CanvasMediaDrop.shared.pending != nil, key == .deselect { return ("finish_canvas_drop", ["choice": "cancel"]) }
        guard EditorObjects.canvas(in: store) != nil else { return nil }
        let selected = EditorObjects.selected(in: store)
        switch key {
        case .selectAll: return EditorObjects.objects(in: store).isEmpty ? nil : ("select_all_objects", [:])
        case .paste:
            if EditorObjects.clipboardHasObjects { return ("paste_objects", [:]) }
            guard EditorObjects.clipboardHasSlide, DeskNavigation.shared.destination == .edit, let item = store.selectedItem, let slide = store.selectedSlide else { return nil }
            return ("paste_slide_from_clipboard", ["item_id": item.id, "after_slide_id": slide.id])
        default: break
        }
        guard let selected else { return nil }
        switch key {
        case .delete: return ("delete_selected_objects", [:])
        case .copy: return ("copy_selected_objects", [:])
        case .cut: return ("cut_selected_objects", [:])
        case .deselect: return ("select_objects", ["object_ids": [String]()])
        case .type:
            guard selected.ids.count == 1, let object = EditorObjects.objects(in: store).first(where: { $0.id == selected.ids[0] }),
                  CanvasTyping.canType(in: object) else { return nil }
            return ("start_canvas_typing", ["object_id": object.id])
        case .left, .right, .up, .down: return ("nudge_selected_objects", ["direction": key.rawValue, "pixels": EditorObjects.step])
        case .largeLeft, .largeRight, .largeUp, .largeDown:
            return ("nudge_selected_objects", ["direction": key.rawValue.dropFirst(5).lowercased(), "pixels": EditorObjects.largeStep])
        case .selectAll, .paste: return nil
        }
    }

    func register(in store: StudioStore) {
        EditorObjects.register(in: store)
        #if os(macOS)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak store] event in
            guard let self, let store, let key = self.key(event), let (name, args) = Self.command(for: key, in: store) else { return event }
            if event.isARepeat {
                // Holding an arrow keeps moving the selection. Holding any other key does nothing more.
                if name == "nudge_selected_objects" { self.hold(args, in: store) }
                return nil
            }
            self.sendHeld(in: store)
            do { try store.perform(name, args); EditorWorkspaceState.shared.message = nil } catch { EditorObjects.report(error) }
            return nil
        }
        #else
        guard watching.isEmpty else { return }
        for (name, has) in [(UITextField.textDidBeginEditingNotification, true), (UITextView.textDidBeginEditingNotification, true),
                            (UITextField.textDidEndEditingNotification, false), (UITextView.textDidEndEditingNotification, false)] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { EditorKeys.shared.fieldHasKeys = has }
            })
        }
        #endif
    }

    /// Every move saves the library, so a held key moves the selection ten times a second by what has built up.
    private func hold(_ args: JSONRecord, in store: StudioStore) {
        let direction = args["direction"] as? String ?? "", pixels = args["pixels"] as? Double ?? 1
        if let held, held.direction != direction { sendHeld(in: store) }
        held = (direction, (held?.pixels ?? 0) + pixels)
        guard sending == nil else { return }
        sending = Task { [weak self, weak store] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, let store else { return }
            self.sending = nil
            self.sendHeld(in: store)
        }
    }

    private func sendHeld(in store: StudioStore) {
        guard let held else { return }
        self.held = nil
        do { try store.perform("nudge_selected_objects", ["direction": held.direction, "pixels": held.pixels]) } catch { EditorObjects.report(error) }
    }

    #if os(macOS)
    /// The editor key pressed in the operator window, while nothing that takes typing or keys of its own has the keyboard.
    private func key(_ event: NSEvent) -> Key? {
        guard let window = event.window, window.identifier?.rawValue.hasPrefix("operator") == true, window.attachedSheet == nil,
              !(window.firstResponder is NSText), !(window.firstResponder is NSControl), !slideHasKeys else { return nil }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": return .selectAll
            case "c": return .copy
            case "x": return .cut
            case "v": return .paste
            default: return nil
            }
        }
        guard modifiers.isEmpty || modifiers == .shift else { return nil }
        let large = modifiers == .shift
        switch event.keyCode {
        case 123: return large ? .largeLeft : .left
        case 124: return large ? .largeRight : .right
        case 125: return large ? .largeDown : .down
        case 126: return large ? .largeUp : .up
        default: break
        }
        guard !large else { return nil }
        switch event.keyCode {
        case 51, 117: return .delete
        case 36, 76: return .type
        // Escape first brings back a window an audience display covers.
        case 53: return OutputRouter.shared.escapableOutputID == nil ? .deselect : nil
        default: return nil
        }
    }
    #endif
}

#if os(iOS)
/// The editor's keys on a keyboard connected to an iPad, as keyboard shortcuts of the operator window. They step aside
/// while a field or text box has the keyboard.
struct EditorKeyShortcuts: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var editor = EditorWorkspaceState.shared
    @ObservedObject private var themes = ThemeSelection.shared
    @ObservedObject private var pen = PenTool.shared
    @ObservedObject private var typing = CanvasTyping.shared
    @ObservedObject private var drop = CanvasMediaDrop.shared
    @ObservedObject private var keys = EditorKeys.shared

    var body: some View {
        ZStack {
            if typing.objectID == nil, !keys.fieldHasKeys, !keys.slideHasKeys, EditorObjects.canvas(in: store) != nil {
                button(.delete, .delete)
                button(.delete, .deleteForward)
                button(.left, .leftArrow); button(.right, .rightArrow); button(.up, .upArrow); button(.down, .downArrow)
                button(.largeLeft, .leftArrow, .shift); button(.largeRight, .rightArrow, .shift)
                button(.largeUp, .upArrow, .shift); button(.largeDown, .downArrow, .shift)
                button(.type, .return)
                if OutputRouter.shared.escapableOutputID == nil { button(.deselect, .escape) }
                button(.selectAll, "a", .command); button(.copy, "c", .command); button(.cut, "x", .command); button(.paste, "v", .command)
            }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }

    private func button(_ key: EditorKeys.Key, _ equivalent: KeyEquivalent, _ modifiers: EventModifiers = []) -> some View {
        Button(key.rawValue) {
            guard let (name, args) = EditorKeys.command(for: key, in: store) else { return }
            do { try store.perform(name, args) } catch { EditorObjects.report(error) }
        }
        .keyboardShortcut(equivalent, modifiers: modifiers)
    }
}
#endif
