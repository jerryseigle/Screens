import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Slide hot keys in the main window: pressing a slide's letter in Run shows it, as clicking it does, and the slide
/// menu's Hot key… opens a keyboard on the slide's tile to choose the letter. The letter is saved on the slide with
/// edit_slide hot_key; pressing it is press_slide_hot_key, so a chatbot does the same. A letter no slide has goes to
/// the saved section pressed with that letter alone (Settings › Sections & Labels).
@MainActor
final class SlideHotKeys {
    static let shared = SlideHotKeys()
    #if os(macOS)
    private var monitor: Any?
    #endif

    func register(in store: StudioStore) {
        store.registerNativeTool(name: "press_slide_hot_key", description: "Press a slide hot key, as pressing the letter in Run does: the slide of the selected presentation with that letter (edit_slide hot_key) is shown as clicking it does, on every display following the service or on the selected display, by the playback scope. When the selected presentation has no slide with that letter, the presentation that is live is used. A disabled slide is only selected. When neither presentation has a slide with that letter, the saved section pressed with the letter alone (hot_key_style plain in update_saved_section) is gone to, as go_to_section does; a slide's own letter always comes first.",
                                 inputs: CommandField.structure([CommandField("key", "string", "The letter, A to Z.")]),
                                 outputSchema: CommandField.structure([
                                    CommandField("key", "string", "The letter pressed."),
                                    CommandField("item_id", "string", "The presentation the slide is in.", required: false),
                                    CommandField("slide_id", "string", "The slide with that letter.", required: false),
                                    CommandField("slide_number", "integer", "Its number in the presentation, from 1.", required: false),
                                    CommandField("shown", "boolean", "The slide was shown; false when it is disabled and was only selected."),
                                    CommandField("section", "string", "The saved section gone to when no slide has the letter.", required: false)
                                 ])) { [weak store] args in
            guard let store else { return [:] }
            return try Self.press(args["key"] as? String ?? "", in: store)
        }
        #if os(macOS)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak store] event in
            guard let store, Self.accepts(event), let letter = event.charactersIgnoringModifiers?.uppercased(),
                  SlideHotKey.letters.contains(letter) else { return event }
            do {
                _ = try store.perform("press_slide_hot_key", ["key": letter])
                return nil
            } catch {
                return event
            }
        }
        #endif
    }

    static func press(_ letter: String, in store: StudioStore) throws -> JSONRecord {
        guard let key = try SlideHotKey.normalized(letter) else { throw StudioError("Press a letter, A to Z.") }
        let live = store.shownSession.servicePlayback.flatMap { position in store.service.items.first { $0.slides.contains { $0.id == position.slideID } } }
        guard let item = [store.selectedItem, live].compactMap({ $0 }).first(where: { $0.slide(withHotKey: key) != nil }),
              let slide = item.slide(withHotKey: key), let index = item.slides.firstIndex(where: { $0.id == slide.id }) else {
            // No slide has the letter, so a section pressed with it alone goes to that section of the live song.
            if let section = store.showSetup.sectionsAndLabels.sections.first(where: { $0.pressedAlone && $0.hotKey?.uppercased() == key }) {
                _ = try store.perform("go_to_section", ["section": section.name])
                return ["key": key, "shown": true, "section": section.name]
            }
            throw StudioError("No slide of \(store.selectedItem?.title ?? "the selected presentation") and no section has the hot key \(key). Give a slide one with edit_slide hot_key, or a section with update_saved_section.")
        }
        var result: JSONRecord = ["key": key, "item_id": item.id, "slide_id": slide.id, "slide_number": index + 1, "shown": !slide.isDisabled]
        // As with a click, a disabled slide never goes live and is only selected.
        if slide.isDisabled {
            _ = try store.perform("select_slide", ["slide_id": slide.id])
        } else if PlaybackButtonSettings.shared.scope == .service {
            _ = try store.perform("take_service_slide", ["slide_id": slide.id])
        } else if let output = store.selectedOutput {
            _ = try store.perform("show_slide", ["output_id": output.id, "slide_id": slide.id])
        } else {
            throw StudioError("Choose a display to show the slide on.")
        }
        return result
    }

    #if os(macOS)
    /// A letter with no Command, Control or Option, in the operator window in Run, while nothing that takes typing has
    /// the keyboard. A field being typed in always keeps its letters.
    static func accepts(_ event: NSEvent) -> Bool {
        guard !event.isARepeat, event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              let window = event.window, window.identifier?.rawValue.hasPrefix("operator") == true,
              window.attachedSheet == nil, !(window.firstResponder is NSText) else { return false }
        let navigation = DeskNavigation.shared
        return navigation.destination == .run && navigation.form == nil
    }
    #endif
}

#if os(iOS)
/// Slide hot keys in the operator window on iPad: each letter a slide of the selected or live presentation has, or a
/// section pressed with its letter alone, answers in Run as the Mac's key listener does. A field being typed in keeps
/// its letters, because iPadOS gives typing first claim on plain keys.
struct SlideHotKeyShortcuts: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared

    private var letters: [String] {
        guard navigation.destination == .run, navigation.form == nil else { return [] }
        let live = store.shownSession.servicePlayback.flatMap { position in store.service.items.first { $0.slides.contains { $0.id == position.slideID } } }
        return SlideHotKey.letters.filter { letter in
            [store.selectedItem, live].contains { $0?.slide(withHotKey: letter) != nil }
                || store.showSetup.sectionsAndLabels.sections.contains { $0.pressedAlone && $0.hotKey?.uppercased() == letter }
        }
    }

    var body: some View {
        ZStack {
            ForEach(letters, id: \.self) { letter in
                Button("Hot key \(letter)") { store.dispatch("press_slide_hot_key", ["key": letter]) { _ in } }
                    .keyboardShortcut(KeyEquivalent(Character(letter.lowercased())), modifiers: [])
            }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
}
#endif

/// A slide's hot key drawn as a key on a keyboard, on its tile and beside its caption.
struct HotKeyCap: View {
    let letter: String
    var size: CGFloat = 10

    var body: some View {
        Text(letter)
            .font(Desk.font(size: size, weight: .bold)).monospaced()
            .foregroundStyle(Desk.primary)
            .frame(minWidth: size + 5)
            .padding(.horizontal, 3).padding(.vertical, 1.5)
            .background(Desk.rounded(size * 0.35).fill(Color(white: 0.16).opacity(0.92)))
            .overlay(Desk.rounded(size * 0.35).strokeBorder(Desk.edge))
            .shadow(color: .black.opacity(0.45), radius: 0, x: 0, y: 1)
            .help("Hot key: press \(letter) in Run to show this slide")
            .accessibilityLabel("Hot key \(letter)")
    }
}

/// Shows the Hot key… popover of a slide's menu on the slide's tile. A slide that plays more than once in an
/// arrangement shows it on its first tile.
struct SlideHotKeyEditorAnchor: ViewModifier {
    @ObservedObject var store: StudioStore
    let itemID: String
    let slideID: String
    let first: Bool
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared

    func body(content: Content) -> some View {
        // Its own anchor, so it never competes with the tile's Section and Label popover.
        content.background {
            Color.clear.popover(isPresented: Binding(get: { first && choices.slideHotKeyEditor?.slideID == slideID },
                                                     set: { if !$0 { run("set_slide_hot_key_editor", ["slide_id": ""]) } }),
                                arrowEdge: .bottom) {
                SlideHotKeyPopover(store: store, itemID: itemID, run: run)
            }
        }
    }
}

/// The Hot key… popover: a keyboard of the letters A to Z. The slide's letter is blue, and a letter another slide of
/// the presentation uses shows that slide's number. Typing a letter chooses it as clicking does; Save keeps it.
private struct SlideHotKeyPopover: View {
    @ObservedObject var store: StudioStore
    let itemID: String
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    @FocusState private var focused: Bool

    private static let rows = ["QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"]

    var body: some View {
        if let editor = choices.slideHotKeyEditor, let item = store.service.items.first(where: { $0.id == itemID }),
           let index = item.slides.firstIndex(where: { $0.id == editor.slideID }) {
            let current = item.slides[index].hotKey ?? ""
            let used = Dictionary(item.slides.enumerated().compactMap { offset, slide in
                slide.hotKey.flatMap { offset == index ? nil : ($0, offset + 1) }
            }, uniquingKeysWith: { first, _ in first })
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Hot key").font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.primary)
                    Spacer()
                    Text("Slide \(index + 1) · \(item.caption(of: item.slides[index]))")
                        .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1)
                }
                Text("Press a letter or click one. In Run, pressing it shows this slide.")
                    .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(Self.rows.enumerated()), id: \.offset) { row, letters in
                        HStack(spacing: 5) {
                            ForEach(letters.map(String.init), id: \.self) { letter in
                                HotKeyChoice(letter: letter, chosen: editor.key == letter, usedBy: used[letter]) { choose(letter, editor) }
                            }
                        }
                        .padding(.leading, CGFloat(row) * 15)
                    }
                }
                .frame(maxWidth: .infinity)
                Text(status(editor.key, used: used))
                    .font(Desk.font(size: 11)).foregroundStyle(editor.key.isEmpty ? Desk.quiet : Desk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sectionNote)
                    .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet).fixedSize(horizontal: false, vertical: true)
                HStack {
                    if !current.isEmpty {
                        Button("Clear") {
                            run("edit_slide", ["slide_id": editor.slideID, "hot_key": ""])
                            close()
                        }
                        .buttonStyle(DeskControl())
                    }
                    Spacer()
                    Button("Cancel") { close() }.buttonStyle(DeskControl()).keyboardShortcut(.cancelAction)
                    Button("Save") {
                        run("edit_slide", ["slide_id": editor.slideID, "hot_key": editor.key, "replace": true])
                        close()
                    }
                    .buttonStyle(DeskControl(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(editor.key == current)
                }
            }
            .padding(16)
            .frame(width: 360)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onKeyPress(phases: .down) { press in
                let letter = press.characters.uppercased()
                if SlideHotKey.letters.contains(letter), press.modifiers.isDisjoint(with: [.command, .control, .option]) {
                    choose(letter, editor)
                    return .handled
                }
                if press.key == .delete || press.key == .deleteForward {
                    run("set_slide_hot_key_editor", ["slide_id": editor.slideID, "key": ""])
                    return .handled
                }
                return .ignored
            }
        }
    }

    private func choose(_ letter: String, _ editor: ScreenChoices.SlideHotKeyEditor) {
        run("set_slide_hot_key_editor", ["slide_id": editor.slideID, "key": editor.key == letter ? "" : letter])
    }

    private func close() { run("set_slide_hot_key_editor", ["slide_id": ""]) }

    /// Sections pressed with a letter alone, which a slide's own letter comes before in this presentation.
    private var sectionNote: String {
        let plain = store.showSetup.sectionsAndLabels.sections.filter(\.pressedAlone).compactMap { section in
            section.hotKey.map { "\(section.name) (\($0.uppercased()))" }
        }
        if plain.isEmpty { return "Sections use Control with a letter, so they never clash with slide hot keys." }
        return "Sections also go by letter: \(plain.joined(separator: ", ")). In this presentation a slide's own letter comes first."
    }

    private func status(_ key: String, used: [String: Int]) -> String {
        if key.isEmpty { return "No hot key chosen." }
        if let other = used[key] { return "Slide \(other) uses \(key) now. Saving moves \(key) to this slide." }
        return "Press \(key) in Run to show this slide."
    }
}

/// One letter of the Hot key… keyboard.
private struct HotKeyChoice: View {
    let letter: String
    let chosen: Bool
    let usedBy: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(letter).font(Desk.font(size: 13, weight: .semibold))
                Text(usedBy.map(String.init) ?? " ").font(Desk.font(size: 8, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(chosen ? Desk.onAccent.opacity(0.8) : Desk.quiet)
            }
            .foregroundStyle(chosen ? Desk.onAccent : usedBy == nil ? Desk.primary : Desk.secondary)
            .frame(width: 27, height: 31)
            .background(Desk.rounded(6).fill(chosen ? Desk.accent : Color.white.opacity(usedBy == nil ? 0.09 : 0.035)))
            .overlay(Desk.rounded(6).strokeBorder(chosen ? Color.clear : Desk.edge))
            .shadow(color: .black.opacity(0.4), radius: 0, x: 0, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(usedBy.map { "Slide \($0) uses \(letter)" } ?? "Use \(letter)")
        .accessibilityLabel(letter)
        .accessibilityValue(chosen ? "Chosen" : usedBy.map { "Used by slide \($0)" } ?? "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
