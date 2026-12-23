import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers

/// Settings › Key Mappings: every key Screens answers to, as ProPresenter's Key Mappings window lists them. All, Menu,
/// Show and Unused tabs, a search, Customized and Conflicts switches, then each menu's commands, the saved sections,
/// macros and overlays with their keys. Clicking a key waits for a new one: Escape stops, Delete removes it, and a
/// key another mapping uses asks before it moves. The gear imports, exports and resets. Every control runs a command
/// from KeyMappings or ScreenChoices.
struct KeyMappingsSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    @ObservedObject private var keys = KeyMappings.shared
    @StateObject private var recorder = KeyRecorder()

    private var page: ScreenChoices.KeyMappingsPage { choices.keyMappingsPage }

    private var search: some View {
        TextField("Search commands or keys", text: Binding(get: { page.query }, set: { run("set_key_mappings_page", ["query": $0]) }))
            .textFieldStyle(.roundedBorder)
    }

    @ViewBuilder private func filters(customized customizedCount: Int, conflicts conflictCount: Int) -> some View {
        Toggle("Customized (\(customizedCount))", isOn: Binding(get: { page.customized }, set: { run("set_key_mappings_page", ["customized": $0]) }))
            .checkboxToggle()
        Toggle("Conflicts (\(conflictCount))", isOn: Binding(get: { page.conflicts }, set: { run("set_key_mappings_page", ["conflicts": $0]) }))
            .checkboxToggle()
        Menu {
            Button("Import Key Mappings…") { run("open_file_chooser", ["purpose": "import_key_mappings"]) }
            Button("Export Key Mappings…") { run("open_file_chooser", ["purpose": "export_key_mappings"]) }
            Divider()
            Button("Reset Key Mappings…") { run("set_key_mappings_page", ["confirming_reset": true]) }
        } label: {
            Image(systemName: "gearshape")
        }
        .macMenuStyle()
        .fixedSize()
        .help("Import, export or reset key mappings")
        .accessibilityLabel("Key mapping options")
    }

    var body: some View {
        let all = keys.entries(in: store)
        let clashes = keys.conflicts(in: all)
        let shown = KeyMappings.filtered(all, filter: page.filter, customized: page.customized, conflicts: page.conflicts,
                                         query: page.query, clashes: clashes)
        let customizedCount = all.filter(\.customized).count
        let conflictCount = all.filter { $0.key.map { clashes[$0] != nil } ?? false }.count
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach([("all", "All"), ("menu", "Menu"), ("show", "Show"), ("unused", "Unused")], id: \.0) { tab in
                    DeskTab(title: tab.1, active: page.filter == tab.0) { run("set_key_mappings_page", ["filter": tab.0]) }
                }
            }
            .deskTabTrack()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Key mappings tabs")
            .padding(.top, 12)
            Form {
                Section {
                    if PhoneLayout.isPhone {
                        VStack(alignment: .leading, spacing: 10) {
                            search
                            HStack(spacing: 10) { filters(customized: customizedCount, conflicts: conflictCount).lineLimit(1).font(.footnote) }
                        }
                    } else {
                        HStack(spacing: 10) {
                            search
                            filters(customized: customizedCount, conflicts: conflictCount)
                        }
                    }
                } footer: {
                    Text("Menu commands, macros and overlays use Command, Control or Option with a key, or a function key, so they never fire while someone types. A section takes a letter alone, pressed in Run as a slide's hot key is, or Control with a letter. A slide's own letter is set with Hot key… on the slide and comes first in its presentation.")
                }
                if shown.isEmpty {
                    Section { Text(page.query.isEmpty ? "Nothing to show here." : "No command or key matches “\(page.query)”.").foregroundStyle(.secondary) }
                }
                ForEach(groups(of: shown), id: \.self) { group in
                    Section(group) {
                        ForEach(shown.filter { $0.group == group }, id: \.id) { entry in
                            row(entry, clashes: clashes)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        #if os(iOS)
        .background { KeyCatcher(recorder: recorder) }
        #endif
        .onAppear { recorder.onKey = { handle($0) } }
        .onChange(of: page.recordingID) { _, id in recorder.listening = id != nil }
        .onDisappear { recorder.listening = false; if page.recordingID != nil { run("set_key_mappings_page", ["recording_id": ""]) } }
        // macOS closes an alert before it runs the button that was pressed, so the buttons close these, not the binding.
        .alert("Conflicting key", isPresented: Binding(get: { page.pendingReplace != nil }, set: { _ in })) {
            Button("Replace") {
                if let pending = page.pendingReplace {
                    attempt(pending.id, key: pending.key, replace: true)
                }
                run("set_key_mappings_page", ["pending_replace_id": ""])
            }
            Button("Cancel", role: .cancel) { run("set_key_mappings_page", ["pending_replace_id": ""]) }
        } message: {
            if let pending = page.pendingReplace, let combo = try? KeyCombo.parse(pending.key) {
                Text("\(combo.symbols) is used by \(pending.usedBy). Do you want to move it to \(all.first { $0.id == pending.id }?.title ?? "this command")?")
            }
        }
        .alert("Reset key mappings?", isPresented: Binding(get: { page.confirmingReset }, set: { _ in })) {
            Button("Reset", role: .destructive) {
                run("reset_key_mappings", [:])
                run("set_key_mappings_page", ["confirming_reset": false])
            }
            Button("Cancel", role: .cancel) { run("set_key_mappings_page", ["confirming_reset": false]) }
        } message: {
            Text("Every menu command goes back to Screens' key, and macros and overlays lose their keys. Section keys stay with their sections.")
        }
    }

    private func groups(of entries: [KeyMappings.Entry]) -> [String] {
        var seen: [String] = []
        for entry in entries where !seen.contains(entry.group) { seen.append(entry.group) }
        return seen
    }

    @ViewBuilder
    private func row(_ entry: KeyMappings.Entry, clashes: [KeyCombo: [KeyMappings.Entry]]) -> some View {
        let others = entry.key.flatMap { clashes[$0] }?.filter { $0.id != entry.id } ?? []
        let recording = page.recordingID == entry.id
        LabeledContent {
            HStack(spacing: 8) {
                if !others.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help("Also used by \(others.map(\.title).joined(separator: " and ")). Change one of them so both work.")
                        .accessibilityLabel("Conflicts with \(others.map(\.title).joined(separator: " and "))")
                }
                if entry.customized, entry.kind == .menu {
                    Button { run("set_key_mapping", ["id": entry.id, "reset": true]) } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(.borderless)
                        .help(entry.defaultKey.map { "Default shortcut: \($0.symbols)" } ?? "Default shortcut: None")
                        .accessibilityLabel("Put back the default key")
                }
                KeyField(key: entry.key, recording: recording) {
                    run("set_key_mappings_page", ["recording_id": recording ? "" : entry.id])
                }
                if entry.key != nil {
                    Button { attempt(entry.id, key: "", replace: false) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.tertiary)
                        .help("Remove the key")
                        .accessibilityLabel("Remove the key")
                }
            }
        } label: {
            Text(entry.title)
            if let issue = page.issue, issue.id == entry.id {
                Text(issue.text)
            } else if entry.kind == .menu, entry.customized {
                Text(entry.defaultKey.map { "Default shortcut: \($0.symbols)" } ?? "Default shortcut: None")
            }
        }
    }

    #if os(iOS)
    /// A key typed on the iPad's keyboard while a mapping waits for one.
    private func handle(_ press: UIKey) {
        guard let id = page.recordingID else { return }
        let modifiers = press.modifierFlags
        if press.keyCode == .keyboardEscape, modifiers.isDisjoint(with: [.command, .control, .alternate, .shift]) {
            run("set_key_mappings_page", ["recording_id": ""])
            return
        }
        if press.keyCode == .keyboardDeleteOrBackspace || press.keyCode == .keyboardDeleteForward,
           modifiers.isDisjoint(with: [.command, .control, .alternate]) {
            attempt(id, key: "", replace: false)
            run("set_key_mappings_page", ["recording_id": ""])
            return
        }
        guard let combo = KeyCombo(press: press) else { return }
        record(combo, for: id)
    }

    private func record(_ combo: KeyCombo, for id: String) {
        run("set_key_mappings_page", ["recording_id": ""])
        if keys.entries(in: store).contains(where: { $0.id != id && $0.key == combo }) {
            run("set_key_mappings_page", ["pending_replace_id": id, "pending_replace_key": combo.name])
        } else {
            attempt(id, key: combo.name, replace: false)
        }
    }
    #else
    /// A key typed while a mapping waits for one.
    private func handle(_ event: NSEvent) {
        guard let id = page.recordingID else { return }
        if event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) {
            run("set_key_mappings_page", ["recording_id": ""])
            return
        }
        if event.keyCode == 51 || event.keyCode == 117, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            attempt(id, key: "", replace: false)
            run("set_key_mappings_page", ["recording_id": ""])
            return
        }
        guard let combo = KeyCombo(event: event) else { return }
        run("set_key_mappings_page", ["recording_id": ""])
        if keys.entries(in: store).contains(where: { $0.id != id && $0.key == combo }) {
            run("set_key_mappings_page", ["pending_replace_id": id, "pending_replace_key": combo.name])
        } else {
            attempt(id, key: combo.name, replace: false)
        }
    }
    #endif

    /// Runs set_key_mapping, showing a refused key beside its mapping.
    private func attempt(_ id: String, key: String, replace: Bool) {
        do {
            _ = try store.perform("set_key_mapping", ["id": id, "key": key, "replace": replace])
            run("set_key_mappings_page", ["issue_id": ""])
        } catch {
            run("set_key_mappings_page", ["issue_id": id, "issue_text": error.localizedDescription])
        }
    }
}

/// A mapping's key, drawn as keycaps. Clicking it waits for a new key.
private struct KeyField: View {
    let key: KeyCombo?
    let recording: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(recording ? "Type a key…" : key?.symbols ?? "Add key")
                .font(.system(size: 12, weight: key == nil || recording ? .regular : .semibold, design: key == nil || recording ? .default : .rounded))
                .foregroundStyle(recording ? Color.accentColor : key == nil ? Color.secondary : Color.primary)
                .frame(minWidth: 86)
                .padding(.vertical, 4).padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(recording ? 0.04 : 0.07)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(recording ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: recording ? 1.5 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(recording ? "Press the new key. Escape stops; Delete removes the key." : "Click, then press the new key")
        .accessibilityLabel(key.map { "Key \($0.name)" } ?? "No key")
        .accessibilityHint("Click, then press the new key")
    }
}

#if os(iOS)
/// Listens for the next key while a mapping waits for one, on the iPad's keyboard.
@MainActor
private final class KeyRecorder: ObservableObject {
    var onKey: ((UIKey) -> Void)?
    @Published var listening = false
}

/// Takes the keyboard while a mapping waits for a key, so the next key pressed reaches KeyRecorder.
private struct KeyCatcher: UIViewRepresentable {
    @ObservedObject var recorder: KeyRecorder

    final class Catcher: UIView {
        weak var recorder: KeyRecorder?
        override var canBecomeFirstResponder: Bool { true }
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let recorder, recorder.listening, let key = presses.first?.key else { return super.pressesBegan(presses, with: event) }
            recorder.onKey?(key)
        }
    }

    func makeUIView(context: Context) -> Catcher {
        let view = Catcher()
        view.recorder = recorder
        return view
    }

    func updateUIView(_ view: Catcher, context: Context) {
        view.recorder = recorder
        if recorder.listening, !view.isFirstResponder { DispatchQueue.main.async { view.becomeFirstResponder() } }
        if !recorder.listening, view.isFirstResponder { view.resignFirstResponder() }
    }
}
#else
/// Listens for the next key while a mapping waits for one, ahead of the menus, so Command keys can be recorded too.
@MainActor
private final class KeyRecorder: ObservableObject {
    var onKey: ((NSEvent) -> Void)?
    private var monitor: Any?

    var listening = false {
        didSet {
            guard listening != oldValue else { return }
            if listening {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, self.listening, !event.isARepeat else { return event }
                    self.onKey?(event)
                    return nil
                }
            } else if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
#endif
