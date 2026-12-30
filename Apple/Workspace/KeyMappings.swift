import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A key and its modifiers, such as Command-Shift-M, Option-Right or F1, written for commands as words joined by
/// hyphens ("Command-Shift-M") and shown on screen with the Mac's symbols (⇧⌘M).
struct KeyCombo: Codable, Hashable {
    var key: String
    var control = false
    var option = false
    var shift = false
    var command = false

    static let arrows = ["Left", "Right", "Up", "Down"]
    static let functionKeys = (1...15).map { "F\($0)" }
    static let punctuation = [",", ".", "-", "=", "'", ";", "/", "[", "]", "\\", "`"]
    static let letters = (UnicodeScalar("A").value...UnicodeScalar("Z").value).compactMap { UnicodeScalar($0).map { String(Character($0)) } }
    static let digits = (0...9).map(String.init)
    /// Every key a mapping can use.
    static let keys = letters + digits + functionKeys + arrows + punctuation + ["Space", "Return", "Delete", "Escape", "Tab"]

    var isFunctionKey: Bool { Self.functionKeys.contains(key) }
    /// Command, Control or Option is held, or it is a function key, so it never fires while someone types.
    var isSafeWhileTyping: Bool { command || control || option || isFunctionKey }

    /// "Command-Shift-M", the form commands take and return.
    var name: String {
        ([control ? "Control" : nil, option ? "Option" : nil, shift ? "Shift" : nil, command ? "Command" : nil].compactMap { $0 } + [key])
            .joined(separator: "-")
    }

    /// "⇧⌘M", as Mac menus show it.
    var symbols: String {
        let glyph = ["Left": "←", "Right": "→", "Up": "↑", "Down": "↓", "Space": "Space", "Return": "↩", "Delete": "⌫", "Escape": "⎋", "Tab": "⇥"][key] ?? key
        return (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + glyph
    }

    init(key: String, control: Bool = false, option: Bool = false, shift: Bool = false, command: Bool = false) {
        self.key = key
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
    }

    /// Reads "Command-Shift-M", "cmd+shift+m", "⇧⌘M" or "F1". Empty text is no key.
    static func parse(_ text: String) throws -> KeyCombo? {
        var rest = text.trimmingCharacters(in: .whitespaces)
        if rest.isEmpty { return nil }
        var combo = KeyCombo(key: "")
        let glyphs: [(Character, WritableKeyPath<KeyCombo, Bool>)] = [("⌃", \.control), ("⌥", \.option), ("⇧", \.shift), ("⌘", \.command)]
        while let first = rest.first, let glyph = glyphs.first(where: { $0.0 == first }) {
            combo[keyPath: glyph.1] = true
            rest.removeFirst()
        }
        // "-" and "+" join the words, except when the key itself is the minus sign ("Command--").
        var parts = rest.components(separatedBy: CharacterSet(charactersIn: "-+")).map { $0.trimmingCharacters(in: .whitespaces) }
        if rest.hasSuffix("-") || rest.hasSuffix("+") {
            parts = Array(parts.dropLast(2)) + [String(rest.last!)]
        }
        guard let last = parts.last, !last.isEmpty else { throw StudioError("Name a key, such as Command-Shift-M, Option-Right or F1.") }
        for word in parts.dropLast() {
            switch word.lowercased() {
            case "command", "cmd", "⌘": combo.command = true
            case "control", "ctrl", "⌃": combo.control = true
            case "option", "opt", "alt", "⌥": combo.option = true
            case "shift", "⇧": combo.shift = true
            default: throw StudioError("\(word) is not a modifier. Use Command, Control, Option or Shift.")
            }
        }
        let aliases = ["←": "Left", "→": "Right", "↑": "Up", "↓": "Down", "esc": "Escape", "enter": "Return", "backspace": "Delete"]
        let key = aliases[last.lowercased()] ?? aliases[last] ?? last
        guard let match = Self.keys.first(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) else {
            throw StudioError("\(last) is not a key Screens can map. Use a letter, a number, F1 to F15, an arrow or a punctuation key.")
        }
        combo.key = match
        return combo
    }

    /// The shortcut a menu item uses.
    var shortcut: KeyboardShortcut {
        var modifiers: EventModifiers = []
        if command { modifiers.insert(.command) }
        if control { modifiers.insert(.control) }
        if option { modifiers.insert(.option) }
        if shift { modifiers.insert(.shift) }
        let equivalent: KeyEquivalent
        switch key {
        case "Left": equivalent = .leftArrow
        case "Right": equivalent = .rightArrow
        case "Up": equivalent = .upArrow
        case "Down": equivalent = .downArrow
        case "Space": equivalent = .space
        case "Return": equivalent = .return
        case "Delete": equivalent = .delete
        case "Escape": equivalent = .escape
        case "Tab": equivalent = .tab
        default:
            if isFunctionKey, let number = Int(key.dropFirst()), let scalar = UnicodeScalar(0xF703 + number) {
                equivalent = KeyEquivalent(Character(scalar))
            } else {
                equivalent = KeyEquivalent(Character(key.lowercased()))
            }
        }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }

    #if os(macOS)
    /// The key pressed, read from the keyboard event.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        let special: [Int: String] = [0xF702: "Left", 0xF703: "Right", 0xF700: "Up", 0xF701: "Down"]
        var key: String?
        if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first?.value {
            if let arrow = special[Int(scalar)] { key = arrow }
            else if (0xF704...0xF712).contains(scalar) { key = "F\(scalar - 0xF703)" }
        }
        if key == nil {
            switch event.keyCode {
            case 49: key = "Space"
            case 36, 76: key = "Return"
            case 51: key = "Delete"
            case 53: key = "Escape"
            case 48: key = "Tab"
            default:
                // The key as it is without Shift, so Shift-1 is "1" with Shift rather than "!".
                let base = (event.characters(byApplyingModifiers: []) ?? "").uppercased()
                key = Self.keys.first { $0 == base }
            }
        }
        guard let key else { return nil }
        self.init(key: key, control: flags.contains(.control), option: flags.contains(.option),
                  shift: flags.contains(.shift), command: flags.contains(.command))
    }
    #else
    /// The key pressed on an iPad's keyboard. Letters and digits are read by their place on the keyboard, so Shift-1
    /// is "1" with Shift rather than "!", as on the Mac.
    init?(press: UIKey) {
        let code = press.keyCode.rawValue
        var key: String?
        switch press.keyCode {
        case .keyboardLeftArrow: key = "Left"
        case .keyboardRightArrow: key = "Right"
        case .keyboardUpArrow: key = "Up"
        case .keyboardDownArrow: key = "Down"
        case .keyboardSpacebar: key = "Space"
        case .keyboardReturnOrEnter, .keypadEnter: key = "Return"
        case .keyboardDeleteOrBackspace: key = "Delete"
        case .keyboardEscape: key = "Escape"
        case .keyboardTab: key = "Tab"
        default:
            if (UIKeyboardHIDUsage.keyboardA.rawValue...UIKeyboardHIDUsage.keyboardZ.rawValue).contains(code) {
                key = Self.letters[code - UIKeyboardHIDUsage.keyboardA.rawValue]
            } else if (UIKeyboardHIDUsage.keyboard1.rawValue...UIKeyboardHIDUsage.keyboard9.rawValue).contains(code) {
                key = String(code - UIKeyboardHIDUsage.keyboard1.rawValue + 1)
            } else if press.keyCode == .keyboard0 {
                key = "0"
            } else if (UIKeyboardHIDUsage.keyboardF1.rawValue...UIKeyboardHIDUsage.keyboardF12.rawValue).contains(code) {
                key = "F\(code - UIKeyboardHIDUsage.keyboardF1.rawValue + 1)"
            } else if (UIKeyboardHIDUsage.keyboardF13.rawValue...UIKeyboardHIDUsage.keyboardF15.rawValue).contains(code) {
                key = "F\(code - UIKeyboardHIDUsage.keyboardF13.rawValue + 13)"
            } else {
                let base = press.charactersIgnoringModifiers.uppercased()
                key = Self.keys.first { $0 == base }
            }
        }
        guard let key else { return nil }
        let flags = press.modifierFlags
        self.init(key: key, control: flags.contains(.control), option: flags.contains(.alternate),
                  shift: flags.contains(.shift), command: flags.contains(.command))
    }
    #endif
}

/// Key Mappings: the keys that run menu commands, go to song sections, run macros and show overlays, as ProPresenter's
/// Key Mappings window lists them. Menu keys start from Screens' defaults and can be changed; macros and overlays
/// have no key until one is given. Keys are kept on each computer, because each has its own keyboard, and can be
/// exported and imported. Section keys are the saved sections' own keys (Settings › Sections & Labels), Control with
/// a letter or digit or a letter pressed alone in Run, shown here too. Slide hot keys are set on each slide with Hot key….
@MainActor
final class KeyMappings: ObservableObject {
    static let shared = KeyMappings(defaults: ScreensPreferences.current)

    enum Kind: String { case menu, section, macro, overlay }

    /// A menu command, its menu and its key out of the box.
    struct MenuCommand {
        let id: String
        let menu: String
        let title: String
        let defaultKey: KeyCombo?
        /// Listed under Show too, as ProPresenter lists its clear groups.
        var show = false
    }

    /// One row of Key Mappings.
    struct Entry {
        let id: String
        let kind: Kind
        let group: String
        let title: String
        let key: KeyCombo?
        let defaultKey: KeyCombo?
        let show: Bool

        /// A menu key changed from Screens' default, or a key given to a macro or overlay. A section's key is part of
        /// the section, so it never counts.
        var customized: Bool {
            switch kind {
            case .menu: key != defaultKey
            case .section: false
            case .macro, .overlay: key != nil
            }
        }
    }

    private static func key(_ key: String, _ modifiers: String = "") -> KeyCombo {
        KeyCombo(key: key, control: modifiers.contains("⌃"), option: modifiers.contains("⌥"), shift: modifiers.contains("⇧"), command: modifiers.contains("⌘"))
    }

    /// Every menu command that can have a key, in menu order.
    static let menuCommands: [MenuCommand] = [
        MenuCommand(id: "screens.settings", menu: "Screens", title: "Settings…", defaultKey: key(",", "⌘")),
        MenuCommand(id: "file.open_service", menu: "File", title: "Open service…", defaultKey: key("O", "⌘")),
        MenuCommand(id: "file.export_service", menu: "File", title: "Export service…", defaultKey: key("S", "⇧⌘")),
        MenuCommand(id: "file.import_lyrics", menu: "File", title: "Import Lyrics…", defaultKey: nil),
        MenuCommand(id: "edit.undo", menu: "Edit", title: "Undo edit", defaultKey: key("Z", "⌘")),
        MenuCommand(id: "edit.redo", menu: "Edit", title: "Redo edit", defaultKey: key("Z", "⇧⌘")),
        MenuCommand(id: "edit.bold", menu: "Edit", title: "Bold", defaultKey: key("B", "⌘")),
        MenuCommand(id: "edit.italic", menu: "Edit", title: "Italic", defaultKey: key("I", "⌘")),
        MenuCommand(id: "edit.underline", menu: "Edit", title: "Underline", defaultKey: key("U", "⌘")),
        MenuCommand(id: "edit.strikethrough", menu: "Edit", title: "Strikethrough", defaultKey: key("X", "⇧⌘")),
        MenuCommand(id: "edit.clear_formatting", menu: "Edit", title: "Clear Formatting", defaultKey: nil),
        MenuCommand(id: "edit.show_grid", menu: "Edit", title: "Show Grid", defaultKey: key("'", "⌘")),
        MenuCommand(id: "edit.show_rulers", menu: "Edit", title: "Show Rulers", defaultKey: key("R", "⌥⌘")),
        MenuCommand(id: "edit.zoom_in", menu: "Edit", title: "Zoom In", defaultKey: key("=", "⌘")),
        MenuCommand(id: "edit.zoom_out", menu: "Edit", title: "Zoom Out", defaultKey: key("-", "⌘")),
        MenuCommand(id: "edit.actual_size", menu: "Edit", title: "Actual Size", defaultKey: key("0", "⌘")),
        MenuCommand(id: "edit.fit_slide", menu: "Edit", title: "Fit Slide", defaultKey: key("0", "⌥⌘")),
        MenuCommand(id: "edit.bring_to_front", menu: "Edit", title: "Bring to Front", defaultKey: key("]", "⇧⌘")),
        MenuCommand(id: "edit.bring_forward", menu: "Edit", title: "Bring Forward", defaultKey: key("]", "⌘")),
        MenuCommand(id: "edit.send_backward", menu: "Edit", title: "Send Backward", defaultKey: key("[", "⌘")),
        MenuCommand(id: "edit.send_to_back", menu: "Edit", title: "Send to Back", defaultKey: key("[", "⇧⌘")),
        MenuCommand(id: "edit.lock", menu: "Edit", title: "Lock or Unlock", defaultKey: key("L", "⇧⌘")),
        MenuCommand(id: "edit.duplicate_objects", menu: "Edit", title: "Duplicate Objects", defaultKey: key("D", "⌘")),
        MenuCommand(id: "edit.group", menu: "Edit", title: "Group", defaultKey: key("G", "⌘")),
        MenuCommand(id: "edit.ungroup", menu: "Edit", title: "Ungroup", defaultKey: key("G", "⇧⌘")),
        MenuCommand(id: "edit.copy_slide", menu: "Edit", title: "Copy Slide", defaultKey: key("C", "⇧⌘")),
        MenuCommand(id: "edit.paste_slide", menu: "Edit", title: "Paste Slide", defaultKey: key("V", "⇧⌘")),
        MenuCommand(id: "edit.duplicate_slide", menu: "Edit", title: "Duplicate Slide", defaultKey: key("D", "⇧⌘")),
        MenuCommand(id: "view.run", menu: "View", title: "Run", defaultKey: key("1", "⌘")),
        MenuCommand(id: "view.edit", menu: "View", title: "Edit", defaultKey: key("2", "⌘")),
        MenuCommand(id: "view.bible", menu: "View", title: "Bible", defaultKey: key("B", "⇧⌘")),
        MenuCommand(id: "view.media_browser", menu: "View", title: "Media Browser", defaultKey: nil),
        MenuCommand(id: "view.themes", menu: "View", title: "Themes…", defaultKey: nil),
        MenuCommand(id: "view.sidebar", menu: "View", title: "Show or Hide Sidebar", defaultKey: key("S", "⌃⌘")),
        MenuCommand(id: "view.arrangements", menu: "View", title: "Arrangements", defaultKey: key("A", "⇧⌘")),
        MenuCommand(id: "view.timeline", menu: "View", title: "Timeline", defaultKey: key("T", "⌥⌘")),
        MenuCommand(id: "view.flow_editor", menu: "View", title: "Flow Editor", defaultKey: key("F", "⇧⌘")),
        MenuCommand(id: "view.show_mode", menu: "View", title: "Show Mode", defaultKey: key("M", "⇧⌘")),
        MenuCommand(id: "view.customize_toolbar", menu: "View", title: "Customize Toolbar…", defaultKey: nil),
        MenuCommand(id: "presentation.next_slide", menu: "Presentation", title: "Next Slide", defaultKey: key("Right", "⌥")),
        MenuCommand(id: "presentation.previous_slide", menu: "Presentation", title: "Previous Slide", defaultKey: key("Left", "⌥")),
        MenuCommand(id: "presentation.next_item", menu: "Presentation", title: "Next Item", defaultKey: key("Down", "⌘")),
        MenuCommand(id: "presentation.previous_item", menu: "Presentation", title: "Previous Item", defaultKey: key("Up", "⌘")),
        MenuCommand(id: "presentation.clear_all", menu: "Presentation", title: "Clear All", defaultKey: key("F1"), show: true),
        MenuCommand(id: "presentation.clear_slides", menu: "Presentation", title: "Clear Slides", defaultKey: key("F2"), show: true),
        MenuCommand(id: "presentation.clear_media", menu: "Presentation", title: "Clear Media", defaultKey: key("F3"), show: true),
        MenuCommand(id: "presentation.clear_overlays", menu: "Presentation", title: "Clear Overlays", defaultKey: key("F4"), show: true),
        MenuCommand(id: "presentation.clear_messages", menu: "Presentation", title: "Clear Messages", defaultKey: key("F5"), show: true),
        MenuCommand(id: "presentation.clear_to_logo", menu: "Presentation", title: "Clear to Logo", defaultKey: key("F6"), show: true),
        MenuCommand(id: "presentation.clear_selected_display", menu: "Presentation", title: "Clear Selected Display", defaultKey: nil, show: true),
        MenuCommand(id: "presentation.find_scripture", menu: "Presentation", title: "Find Scripture", defaultKey: key("F", "⌥⌘"), show: true),
        MenuCommand(id: "presentation.transitions", menu: "Presentation", title: "Transitions…", defaultKey: nil),
        MenuCommand(id: "presentation.song_tools", menu: "Presentation", title: "Song and Slide Tools…", defaultKey: key("T", "⇧⌘")),
        MenuCommand(id: "displays.edit_looks", menu: "Displays", title: "Edit Looks…", defaultKey: nil),
        MenuCommand(id: "displays.stage_layouts", menu: "Displays", title: "Stage Layouts…", defaultKey: key("L", "⌥⌘")),
        MenuCommand(id: "displays.identify", menu: "Displays", title: "Identify Displays", defaultKey: key("I", "⌥⌘")),
        MenuCommand(id: "displays.audience", menu: "Displays", title: "Audience Screens", defaultKey: key("A", "⌥⌘"), show: true),
        MenuCommand(id: "displays.preview_selected", menu: "Displays", title: "Preview selected display", defaultKey: nil),
        MenuCommand(id: "displays.close_outputs", menu: "Displays", title: "Close Physical Outputs", defaultKey: key("D", "⌃⇧⌘")),
        MenuCommand(id: "window.display_panel", menu: "Window", title: "Detach or Attach Display Panel", defaultKey: nil),
        MenuCommand(id: "window.ask_ai", menu: "Window", title: "Detach or Attach Ask AI", defaultKey: nil)
    ] + (DirectorSetup.isOnScreen ? [
        MenuCommand(id: "presentation.director", menu: "Presentation", title: "Director", defaultKey: nil, show: true),
        MenuCommand(id: "presentation.hold_director", menu: "Presentation", title: "Hold Director", defaultKey: nil, show: true)
    ] : [])

    /// Keys macOS keeps for itself: quitting, closing, hiding, minimizing, copy and paste, switching apps and
    /// screenshots, which the operator display must keep.
    static let reserved: [KeyCombo: String] = [
        key("Q", "⌘"): "quitting", key("W", "⌘"): "closing windows", key("H", "⌘"): "hiding Screens", key("H", "⌥⌘"): "hiding other apps",
        key("M", "⌘"): "minimizing", key("C", "⌘"): "Copy", key("V", "⌘"): "Paste", key("X", "⌘"): "Cut", key("A", "⌘"): "Select All",
        key("Tab", "⌘"): "switching apps", key("Space", "⌘"): "Spotlight", key("`", "⌘"): "switching windows",
        key("3", "⇧⌘"): "screenshots", key("4", "⇧⌘"): "screenshots", key("5", "⇧⌘"): "screenshots", key("Escape", "⌥⌘"): "Force Quit"
    ]

    /// Changed menu keys (nil means none) and the keys given to macros and overlays, by mapping ID.
    @Published private(set) var custom: [String: KeyCombo?] = [:]
    private let defaults: UserDefaults
    private let storageKey = "screens.keyMappings"
    #if os(macOS)
    private var monitor: Any?
    #endif

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey), let saved = try? JSONDecoder().decode([String: KeyCombo?].self, from: data) {
            custom = saved
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(custom) { defaults.set(data, forKey: storageKey) }
    }

    // MARK: Reading

    /// The key a menu command uses now, for its menu item.
    func key(for id: String) -> KeyCombo? {
        if let changed = custom[id] { return changed }
        return Self.menuCommands.first { $0.id == id }?.defaultKey
    }

    /// The shortcut a menu item shows and answers to.
    func shortcut(_ id: String) -> KeyboardShortcut? { key(for: id)?.shortcut }

    /// Every mapping: menu commands, then saved sections, macros and overlays.
    func entries(in store: StudioStore) -> [Entry] {
        var list = Self.menuCommands.map { command in
            Entry(id: command.id, kind: .menu, group: "\(command.menu) Menu", title: command.title, key: key(for: command.id),
                  defaultKey: command.defaultKey, show: command.show)
        }
        list += store.showSetup.sectionsAndLabels.sections.map { section in
            Entry(id: "section.\(section.id)", kind: .section, group: "Sections", title: "Go to \(section.name)",
                  key: section.hotKey.flatMap { $0.isEmpty ? nil : KeyCombo(key: $0.uppercased(), control: !section.pressedAlone) }, defaultKey: nil, show: true)
        }
        list += store.showSetup.macros.map { macro in
            Entry(id: "macro.\(macro.id)", kind: .macro, group: "Macros", title: macro.name, key: custom["macro.\(macro.id)"] ?? nil, defaultKey: nil, show: true)
        }
        list += store.showSetup.overlays.map { overlay in
            Entry(id: "overlay.\(overlay.id)", kind: .overlay, group: "Overlays", title: "Show or hide \(overlay.name)",
                  key: custom["overlay.\(overlay.id)"] ?? nil, defaultKey: nil, show: true)
        }
        return list
    }

    /// Keys more than one mapping uses. A key a menu command or section uses keeps working for it; a macro or
    /// overlay on the same key waits until the clash is fixed, as ProPresenter's new bindings do.
    func conflicts(in entries: [Entry]) -> [KeyCombo: [Entry]] {
        Dictionary(grouping: entries.filter { $0.key != nil }, by: { $0.key! }).filter { $0.value.count > 1 }
    }

    func record(_ entry: Entry, conflicts: [KeyCombo: [Entry]]) -> JSONRecord {
        var result: JSONRecord = ["id": entry.id, "kind": entry.kind.rawValue, "group": entry.group, "title": entry.title,
                                  "customized": entry.customized, "show": entry.show]
        result["key"] = entry.key?.name
        result["symbols"] = entry.key?.symbols
        result["default_key"] = entry.defaultKey?.name
        if let key = entry.key, let others = conflicts[key] {
            result["conflicts_with"] = others.filter { $0.id != entry.id }.map(\.title)
        }
        return result
    }

    // MARK: Changing

    /// Gives a mapping its key, or none with nil. A key another mapping uses is refused unless replace is true,
    /// which takes it from the other one. A section takes a letter alone (pressed only in Run, when nothing is
    /// being typed, as a slide's hot key is) or Control with a letter or digit; everything else needs Command, Control
    /// or Option, or a function key, so no mapping fires while someone types.
    func set(_ id: String, to combo: KeyCombo?, replace: Bool, in store: StudioStore) throws {
        let all = entries(in: store)
        guard let entry = all.first(where: { $0.id == id }) else { throw StudioError("Choose a mapping from get_key_mappings.") }
        if let combo {
            if entry.kind == .section {
                let letter = KeyCombo.letters.contains(combo.key)
                guard !combo.command, !combo.option, !combo.shift, letter || (combo.control && KeyCombo.digits.contains(combo.key)) else {
                    throw StudioError("A section's key is a letter pressed alone in Run, such as C, or Control with a letter or number, such as Control-C.")
                }
            } else {
                guard combo.isSafeWhileTyping else {
                    throw StudioError("Use Command, Control or Option with the key, or a function key, so it never fires while someone types. A single letter is a slide's hot key, set with Hot key… on the slide.")
                }
                if let use = Self.reserved[combo] { throw StudioError("macOS uses \(combo.name) for \(use). Choose another key.") }
            }
            let stored = combo
            let others = all.filter { $0.id != id && $0.key == stored }
            if !others.isEmpty {
                guard replace else {
                    throw StudioError("\(stored.name) is used by \(others.map(\.title).joined(separator: " and ")). Pass replace true to move it here.")
                }
                for other in others { try clear(other, in: store) }
            }
            try apply(entry, stored, in: store)
        } else {
            try clear(entry, in: store)
        }
    }

    private func apply(_ entry: Entry, _ combo: KeyCombo?, in store: StudioStore) throws {
        switch entry.kind {
        case .section:
            _ = try store.perform("update_saved_section", ["section_id": String(entry.id.dropFirst("section.".count)), "hot_key": combo?.key.lowercased() ?? "",
                                                        "hot_key_style": combo.map { $0.control ? "control" : "plain" } ?? "control"])
        case .menu:
            if combo == entry.defaultKey { custom.removeValue(forKey: entry.id) } else { custom[entry.id] = .some(combo) }
            save()
        case .macro, .overlay:
            if let combo { custom[entry.id] = .some(combo) } else { custom.removeValue(forKey: entry.id) }
            save()
        }
    }

    private func clear(_ entry: Entry, in store: StudioStore) throws { try apply(entry, nil, in: store) }

    /// Puts a menu command back to its key out of the box, or takes the key from a macro or overlay.
    func reset(_ id: String, in store: StudioStore) throws {
        guard let entry = entries(in: store).first(where: { $0.id == id }) else { throw StudioError("Choose a mapping from get_key_mappings.") }
        guard entry.kind != .section else { throw StudioError("A section's key is part of the section. Change it with set_key_mapping or in Settings › Sections & Labels.") }
        custom.removeValue(forKey: id)
        save()
    }

    /// Puts every menu key back and takes the keys from macros and overlays. Section keys stay with their sections.
    func resetAll() {
        custom = [:]
        save()
    }

    /// The keys this computer has changed or given, for Export Key Mappings.
    func exported(in store: StudioStore) -> JSONRecord {
        let all = entries(in: store)
        var mappings: JSONRecord = [:]
        for (id, value) in custom {
            var record: JSONRecord = ["key": value?.name ?? ""]
            record["title"] = all.first { $0.id == id }?.title
            mappings[id] = record
        }
        return ["format": "Screens key mappings", "version": 1, "mappings": mappings]
    }

    /// Takes in exported key mappings. Keys for macros and overlays this library doesn't have are skipped, and a
    /// key that clashes is kept and listed under Conflicts, as ProPresenter does.
    func importMappings(_ document: JSONRecord) throws -> (imported: Int, skipped: [String]) {
        guard document["format"] as? String == "Screens key mappings", let mappings = document["mappings"] as? JSONRecord else {
            throw StudioError("This file isn't Screens key mappings. Choose a file made with Export Key Mappings.")
        }
        var imported = 0, skipped: [String] = []
        var next = custom
        for (id, value) in mappings {
            let text = (value as? JSONRecord)?["key"] as? String ?? value as? String ?? ""
            let known = Self.menuCommands.contains { $0.id == id } || id.hasPrefix("macro.") || id.hasPrefix("overlay.")
            let combo: KeyCombo?
            do { combo = try KeyCombo.parse(text) } catch { skipped.append(id); continue }
            guard known, combo.map({ $0.isSafeWhileTyping && Self.reserved[$0] == nil }) ?? true else {
                skipped.append(id); continue
            }
            next[id] = .some(combo)
            imported += 1
        }
        custom = next
        save()
        return (imported, skipped)
    }

    // MARK: Commands and keys

    func register(in store: StudioStore) {
        let entryList = CommandField("mappings", "array", "Each mapping: id, kind (menu, section, macro or overlay), group (such as Presentation Menu or Macros), title, key (such as Command-Shift-M) and symbols (⇧⌘M) when it has one, default_key for a menu command, customized, show (listed under Show) and conflicts_with.", items: ["type": "object"])
        let readOutput = CommandField.structure([
            entryList,
            CommandField("customized_count", "integer", "Mappings changed from Screens' defaults, or given a key."),
            CommandField("conflict_count", "integer", "Mappings that share a key with another.")
        ])
        store.registerNativeTool(name: "get_key_mappings", description: "Read Key Mappings, as Settings › Key Mappings lists them: the key of every menu command (with its default), saved section (Control with a letter or digit, or a letter pressed alone in Run), macro and overlay. A filter, customized, conflicts or query narrow the list as the page's All, Menu, Show and Unused tabs, Customized and Conflicts switches and search do. Slide hot keys are per slide (edit_slide hot_key).",
                                 inputs: CommandField.structure([
                                    CommandField("filter", "string", "all, menu (menu commands), show (sections, macros, overlays and clears) or unused (no key).", required: false, choices: ["all", "menu", "show", "unused"]),
                                    CommandField("customized", "boolean", "Only mappings changed from the defaults or given a key.", required: false),
                                    CommandField("conflicts", "boolean", "Only mappings that share a key with another.", required: false),
                                    CommandField("query", "string", "Words in the command's name or its key, such as Clear or Command-Shift.", required: false)
                                 ]), outputSchema: readOutput, readOnly: true) { [self, weak store] args in
            guard let store else { return [:] }
            let all = entries(in: store)
            let clashes = conflicts(in: all)
            let shown = Self.filtered(all, filter: args["filter"] as? String ?? "all", customized: args["customized"] as? Bool == true,
                                      conflicts: args["conflicts"] as? Bool == true, query: args["query"] as? String ?? "", clashes: clashes)
            return ["mappings": shown.map { record($0, conflicts: clashes) },
                    "customized_count": all.filter(\.customized).count,
                    "conflict_count": all.filter { $0.key.map { clashes[$0] != nil } ?? false }.count]
        }
        store.registerNativeTool(name: "set_key_mapping", description: "Give a menu command, saved section, macro or overlay its key, as recording a key in Settings › Key Mappings does, or remove it with an empty key. Menu commands, macros and overlays need Command, Control or Option, or a function key (F1 to F15); a section's key is a letter pressed alone in Run (such as C, which a slide's own hot key in its presentation comes before) or Control with a letter or number (Control-C). Keys macOS keeps (Command-Q, Command-C, screenshots) are refused. A key another mapping uses is refused unless replace is true, which takes it from the other. reset puts a menu command back to its default or removes a macro's or overlay's key.",
                                 inputs: CommandField.structure([
                                    CommandField("id", "string", "Mapping ID from get_key_mappings, such as presentation.clear_all, macro.<id> or overlay.<id>."),
                                    CommandField("key", "string", "The key, such as Command-Shift-M, Control-C, Option-Right or F7. Empty removes it.", required: false),
                                    CommandField("replace", "boolean", "Take the key from another mapping that uses it.", required: false),
                                    CommandField("reset", "boolean", "Put a menu command back to its default key, or remove a macro's or overlay's key.", required: false)
                                 ]), outputSchema: CommandField.structure([entryList])) { [self, weak store] args in
            guard let store else { return [:] }
            let id = args["id"] as? String ?? ""
            if args["reset"] as? Bool == true {
                try reset(id, in: store)
            } else {
                guard let text = args["key"] as? String else { throw StudioError("Give a key, an empty key to remove it, or reset true.") }
                try set(id, to: try KeyCombo.parse(text), replace: args["replace"] as? Bool == true, in: store)
            }
            let all = entries(in: store)
            let clashes = conflicts(in: all)
            return ["mappings": all.filter { $0.id == id }.map { record($0, conflicts: clashes) }]
        }
        store.registerNativeTool(name: "reset_key_mappings", description: "Put every menu command back to Screens' default key and take the keys from macros and overlays, as Reset Key Mappings… in Settings › Key Mappings does after asking. Section keys stay with their sections.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self] _ in
            resetAll()
            return ["ok": true]
        }
        store.registerNativeTool(name: "export_key_mappings", description: "Save this computer's changed and given keys to a file, as Export Key Mappings… in Settings › Key Mappings does, to bring them to another computer with import_key_mappings.",
                                 inputs: CommandField.structure([CommandField("path", "string", "Where to save the file, ending in .json.")]),
                                 outputSchema: CommandField.structure([CommandField("path", "string", "The file saved."), CommandField("count", "integer", "Mappings saved.")])) { [self, weak store] args in
            guard let store, let path = args["path"] as? String, !path.isEmpty else { throw StudioError("Give a path to save to.") }
            let document = exported(in: store)
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), options: .atomic)
            return ["path": path, "count": (document["mappings"] as? JSONRecord)?.count ?? 0]
        }
        store.registerNativeTool(name: "import_key_mappings", description: "Take in keys saved with export_key_mappings, as Import Key Mappings… in Settings › Key Mappings does. Keys for macros and overlays this library doesn't have are skipped; a key that clashes is kept and listed under Conflicts.",
                                 inputs: CommandField.structure([CommandField("path", "string", "The file to read.")]),
                                 outputSchema: CommandField.structure([CommandField("imported", "integer", "Mappings taken in."),
                                                                       CommandField("skipped", "array", "Mapping IDs left out.", items: ["type": "string"])])) { [self] args in
            guard let path = args["path"] as? String, !path.isEmpty else { throw StudioError("Choose a key mappings file.") }
            let data = try Data(contentsOf: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            guard let document = (try? JSONSerialization.jsonObject(with: data)) as? JSONRecord else { throw StudioError("This file isn't Screens key mappings.") }
            let result = try importMappings(document)
            return ["imported": result.imported, "skipped": result.skipped]
        }
        #if os(macOS)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak store] event in
            guard let self, let store, !event.isARepeat, let combo = KeyCombo(event: event), self.handle(combo, event: event, in: store) else { return event }
            return nil
        }
        #endif
    }

    static func filtered(_ entries: [Entry], filter: String, customized: Bool, conflicts: Bool, query: String, clashes: [KeyCombo: [Entry]]) -> [Entry] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
            switch filter {
            case "menu": if entry.kind != .menu { return false }
            case "show": if !entry.show { return false }
            case "unused": if entry.key != nil { return false }
            default: break
            }
            if customized, !entry.customized { return false }
            if conflicts, !(entry.key.map { clashes[$0] != nil } ?? false) { return false }
            if words.isEmpty { return true }
            return entry.title.localizedCaseInsensitiveContains(words) || entry.group.localizedCaseInsensitiveContains(words)
                || (entry.key?.name.localizedCaseInsensitiveContains(words) ?? false) || (entry.key?.symbols.contains(words) ?? false)
        }
    }

    #if os(macOS)
    /// Runs a macro's or overlay's key pressed in the operator window. Menu commands and sections answer through
    /// their menu items; a macro or overlay sharing their key waits until the clash is fixed.
    private func handle(_ combo: KeyCombo, event: NSEvent, in store: StudioStore) -> Bool {
        guard let window = event.window, window.identifier?.rawValue.hasPrefix("operator") == true, window.attachedSheet == nil else { return false }
        // While someone types, only keys with Command or a function key are taken.
        if window.firstResponder is NSText, !(combo.command || combo.isFunctionKey) { return false }
        let all = entries(in: store)
        let matches = all.filter { $0.key == combo }
        guard matches.count == 1, let entry = matches.first else { return false }
        let target = String(entry.id.drop { $0 != "." }.dropFirst())
        switch entry.kind {
        case .macro: store.dispatch("run_macro", ["macro_id": target]) { _ in }
        case .overlay: store.dispatch("toggle_overlay", ["overlay_id": target]) { _ in }
        default: return false
        }
        return true
    }
    #else
    /// The macros and overlays whose key belongs to them alone, which the operator window answers to on iPad as the
    /// Mac's key listener does. A macro or overlay sharing a key waits until the clash is fixed.
    func showKeys(in store: StudioStore) -> [(entry: Entry, key: KeyCombo, command: String, arguments: JSONRecord)] {
        let all = entries(in: store)
        return all.compactMap { entry in
            guard let key = entry.key, entry.kind == .macro || entry.kind == .overlay,
                  all.filter({ $0.key == key }).count == 1 else { return nil }
            let target = String(entry.id.drop { $0 != "." }.dropFirst())
            return entry.kind == .macro ? (entry, key, "run_macro", ["macro_id": target]) : (entry, key, "toggle_overlay", ["overlay_id": target])
        }
    }
    #endif
}

#if os(iOS)
/// The keys of macros and overlays in the operator window on iPad, as keyboard shortcuts of the window itself.
struct ShowKeyShortcuts: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var keys = KeyMappings.shared

    var body: some View {
        ZStack {
            ForEach(keys.showKeys(in: store), id: \.entry.id) { item in
                Button(item.entry.title) { store.dispatch(item.command, item.arguments) { _ in } }
                    .keyboardShortcut(item.key.shortcut)
            }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
}
#endif

/// The key a macro or overlay answers to, shown on its tile in the Controls drawer.
struct MappedKeyLabel: View {
    let key: KeyCombo

    var body: some View {
        Text(key.symbols)
            .font(Desk.font(size: 10, weight: .bold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(.black.opacity(0.25), in: Capsule())
            .help("Key: \(key.name). Change it in Settings › Key Mappings.")
            .accessibilityLabel("Key \(key.name)")
    }
}

extension View {
    /// The key Key Mappings gives this menu command.
    func mappedShortcut(_ id: String) -> some View {
        keyboardShortcut(KeyMappings.shared.shortcut(id))
    }
}
