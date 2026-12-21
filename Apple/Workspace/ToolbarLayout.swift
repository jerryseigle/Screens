#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Whether Ask AI is in the toolbar. When an operator takes it out with Customize Toolbar, it waits at the foot of
/// the Display panel beside Send to instead, so it always has exactly one home (Jerry, December 2026).
@MainActor
final class ToolbarPresence: ObservableObject {
    static let shared = ToolbarPresence()
    @Published private(set) var askAIInToolbar = true

    /// Reads the toolbar's buttons again after one is added, removed or rearranged.
    func update(from toolbar: NSToolbar) {
        let present = toolbar.items.contains { $0.itemIdentifier == ToolbarLayout.askAI }
        if present != askAIInToolbar { askAIInToolbar = present }
    }
}

/// Which buttons the Mac toolbar shows and in what order. Customize Toolbar (right-click the toolbar, or
/// View › Customize Toolbar…) arranges them by hand, these commands do the same, and the Mac remembers the result.
@MainActor
enum ToolbarLayout {
    static let modes = NSToolbarItem.Identifier("workspace-modes")
    static let playback = NSToolbarItem.Identifier("workspace-transport")
    static let layers = NSToolbarItem.Identifier("workspace-layers")
    static let live = NSToolbarItem.Identifier("workspace-broadcast")
    static let askAI = NSToolbarItem.Identifier("workspace-chat")

    /// The operator window's toolbar, once the window has one.
    static weak var toolbar: NSToolbar?

    /// A button an operator can place: the name commands use and the name Customize Toolbar shows.
    private struct Entry {
        let name: String
        let identifier: NSToolbarItem.Identifier
        let title: String
    }

    private static let entries: [Entry] = [
        Entry(name: "modes", identifier: modes, title: "Workspace"),
        Entry(name: "playback", identifier: playback, title: "Playback"),
        Entry(name: "layers", identifier: layers, title: "Clear Layers"),
        Entry(name: "live", identifier: live, title: "Live"),
        Entry(name: "ask_ai", identifier: askAI, title: ChatAppSettings.toolbarTitle),
        Entry(name: "flexible_space", identifier: .flexibleSpace, title: "Flexible Space"),
        Entry(name: "space", identifier: .space, title: "Space")
    ]

    /// The arrangement a new Mac starts with, and the one Customize Toolbar's default set restores. The pills sit
    /// side by side with macOS's own spacing and no added spaces (Jerry, December 2026).
    static let defaultIdentifiers: [NSToolbarItem.Identifier] = [modes, playback, layers, live, askAI]

    /// Everything Customize Toolbar offers. Spaces can be placed any number of times; each button once.
    static var allowedIdentifiers: [NSToolbarItem.Identifier] { entries.map(\.identifier) }

    static func paletteTitle(for identifier: NSToolbarItem.Identifier) -> String? {
        entries.first { $0.identifier == identifier }?.title
    }

    private static func name(of identifier: NSToolbarItem.Identifier) -> String? {
        entries.first { $0.identifier == identifier }?.name
    }

    private static func isSpace(_ identifier: NSToolbarItem.Identifier) -> Bool {
        identifier == .flexibleSpace || identifier == .space
    }

    private static func state() -> JSONRecord {
        let placed = toolbar?.items.map(\.itemIdentifier) ?? defaultIdentifiers
        let names = placed.compactMap(name(of:))
        let missing = entries.filter { !isSpace($0.identifier) && !placed.contains($0.identifier) }.map(\.name)
        let showing = Set(toolbar?.visibleItems?.map(\.itemIdentifier) ?? placed)
        let overflow = placed.filter { !isSpace($0) && !showing.contains($0) }.compactMap(name(of:))
        return ["items": names, "available": missing, "overflow": overflow, "default_items": defaultIdentifiers.compactMap(name(of:)),
                "customizing": toolbar?.customizationPaletteIsRunning ?? false, "has_toolbar": toolbar != nil,
                "ask_ai_in_display_panel": !ToolbarPresence.shared.askAIInToolbar]
    }

    /// Replaces the toolbar's buttons with these, in this order, as dragging them in Customize Toolbar does.
    private static func apply(_ identifiers: [NSToolbarItem.Identifier]) throws {
        guard let toolbar else { throw StudioError("Open the operator window to arrange its toolbar.") }
        while !toolbar.items.isEmpty { toolbar.removeItem(at: toolbar.items.count - 1) }
        for (index, identifier) in identifiers.enumerated() { toolbar.insertItem(withItemIdentifier: identifier, at: index) }
    }

    /// Puts a button into the toolbar at this position, or moves it there if it is already in. Without a position it
    /// goes back to its standard place: after the buttons that come before it in the default arrangement.
    @discardableResult
    static func add(_ identifier: NSToolbarItem.Identifier, at position: Int? = nil) throws -> Int {
        guard let toolbar else { throw StudioError("Open the operator window to arrange its toolbar.") }
        if let current = toolbar.items.firstIndex(where: { $0.itemIdentifier == identifier }) { toolbar.removeItem(at: current) }
        let placed = toolbar.items.map(\.itemIdentifier)
        let index: Int
        if let position {
            index = min(max(position, 0), placed.count)
        } else {
            let before = defaultIdentifiers.prefix(while: { $0 != identifier })
            index = (placed.lastIndex(where: { before.contains($0) }) ?? -1) + 1
        }
        toolbar.insertItem(withItemIdentifier: identifier, at: index)
        return index
    }

    /// Where a button dropped at this point on the screen lands among the toolbar's buttons, or nil when the point
    /// is not on the operator window's toolbar.
    static func dropIndex(atScreenPoint point: NSPoint) -> Int? {
        guard let toolbar, let window = toolbarWindow(under: point) else { return nil }
        let frames = itemFrames(in: window)
        // The drop goes before the first button whose middle is to its right.
        for (index, item) in toolbar.items.enumerated() {
            if let frame = frames[item.itemIdentifier], point.x < frame.midX { return index }
        }
        return toolbar.items.count
    }

    /// The operator window, when this point on the screen is over its toolbar.
    static func toolbarWindow(under point: NSPoint) -> NSWindow? {
        guard let toolbar, toolbar.isVisible,
              let window = NSApp.windows.first(where: { $0.toolbar === toolbar && $0.isVisible }) else { return nil }
        let local = window.convertPoint(fromScreen: point)
        guard local.x >= 0, local.x <= window.frame.width,
              local.y >= window.contentLayoutRect.maxY, local.y <= window.frame.height else { return nil }
        return window
    }

    /// The screen frame of each toolbar button showing, from the window's accessibility tree, where AppKit names each
    /// button by its identifier. Buttons in the overflow menu have none.
    private static func itemFrames(in window: NSWindow) -> [NSToolbarItem.Identifier: CGRect] {
        var frames: [NSToolbarItem.Identifier: CGRect] = [:]
        let known = Set(entries.map(\.identifier.rawValue))
        func visit(_ raw: Any, depth: Int) {
            let node = raw as AnyObject
            if let name = node.accessibilityIdentifier?(), known.contains(name), frames[.init(name)] == nil {
                let frame = node.accessibilityFrame?() ?? .zero
                if !frame.isEmpty { frames[.init(name)] = frame }
                return
            }
            guard depth < 4 else { return }
            for child in node.accessibilityChildren?() ?? [] { visit(child, depth: depth + 1) }
        }
        for child in window.accessibilityChildren() ?? [] where (child as AnyObject).accessibilityRole?() == .toolbar {
            visit(child, depth: 0)
        }
        return frames
    }

    static func register(in store: StudioStore) {
        let names = entries.map(\.name)
        let layout = CommandField.structure([
            CommandField("items", "array", "The toolbar's buttons and spaces, left to right.", items: ["type": "string", "enum": names]),
            CommandField("available", "array", "Buttons that are not in the toolbar and can be added.", items: ["type": "string", "enum": names]),
            CommandField("overflow", "array", "Buttons in the toolbar that a narrow window has moved into its » menu, where they still work. Widening the window brings them back.", items: ["type": "string", "enum": names]),
            CommandField("default_items", "array", "The arrangement reset_toolbar_layout restores.", items: ["type": "string", "enum": names]),
            CommandField("customizing", "boolean", "Customize Toolbar is open."),
            CommandField("has_toolbar", "boolean", "The operator window's toolbar is installed. Without it, items shows the default arrangement."),
            CommandField("ask_ai_in_display_panel", "boolean", "Ask AI is out of the toolbar, so its button sits at the foot of the Display panel beside Send to. open_chat_app does what either button does.")
        ])
        store.registerNativeTool(name: "get_toolbar_layout", description: "Read which buttons the Mac toolbar shows, in order, which can be added, and whether Customize Toolbar is open. modes is Run, Edit, Bible, Media, Themes and Controls; playback is the previous item, Next and next item buttons; layers is Clear All and the layer buttons; live opens the streaming and recording studio; ask_ai opens the chatbot, and moves to the foot of the Display panel when it is left out of the toolbar. In a narrow window Ask AI goes into the overflow menu first, then Live, then playback, then layers.",
                                 inputs: CommandField.structure([]), outputSchema: layout, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "set_toolbar_layout", description: "Arrange the Mac toolbar's buttons and spaces left to right, as dragging them in Customize Toolbar does. Leave a button out to remove it. Each button can appear once; flexible_space and space can repeat. The Mac remembers the arrangement.",
                                 inputs: CommandField.structure([CommandField("items", "array", "Buttons and spaces, left to right.", items: ["type": "string", "enum": names])]),
                                 outputSchema: layout) { args in
            guard let requested = args["items"] as? [String] else { throw StudioError("List the toolbar's buttons in order.") }
            let identifiers = try requested.map { name -> NSToolbarItem.Identifier in
                guard let entry = entries.first(where: { $0.name == name }) else {
                    throw StudioError("\(name) is not a toolbar button. Choose from \(names.joined(separator: ", ")).")
                }
                return entry.identifier
            }
            let buttons = identifiers.filter { !isSpace($0) }
            if Set(buttons).count != buttons.count { throw StudioError("Place each toolbar button only once.") }
            try apply(identifiers)
            return state()
        }
        let buttonNames = entries.filter { !isSpace($0.identifier) }.map(\.name)
        store.registerNativeTool(name: "add_toolbar_button", description: "Put one button into the Mac toolbar, as Command-dragging Ask AI from the foot of the Display panel onto the toolbar, or choosing Move to Toolbar from its right-click menu, does. A button already in the toolbar moves to the position. Without a position it returns to its standard place.",
                                 inputs: CommandField.structure([
                                    CommandField("item", "string", "The button to put in the toolbar.", choices: buttonNames),
                                    CommandField("position", "integer", "Where it goes, counted from 0 at the left of the toolbar's items as get_toolbar_layout lists them. Leave it out for the button's standard place.", required: false, min: 0)
                                 ]), outputSchema: layout) { args in
            guard let name = args["item"] as? String, let entry = entries.first(where: { $0.name == name && !isSpace($0.identifier) }) else {
                throw StudioError("Choose a toolbar button: \(buttonNames.joined(separator: ", ")).")
            }
            try add(entry.identifier, at: (args["position"] as? NSNumber)?.intValue)
            return state()
        }
        store.registerNativeTool(name: "reset_toolbar_layout", description: "Put the Mac toolbar back to its standard arrangement, as dragging the default set into Customize Toolbar does.",
                                 inputs: CommandField.structure([]), outputSchema: layout) { _ in
            try apply(defaultIdentifiers)
            return state()
        }
        store.registerNativeTool(name: "show_toolbar_customization", description: "Open or close Customize Toolbar, as right-clicking the toolbar or View › Customize Toolbar… does. set_toolbar_layout makes the same changes without it.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open Customize Toolbar.")]),
                                 outputSchema: layout) { args in
            guard let visible = args["visible"] as? Bool else { throw StudioError("Choose whether Customize Toolbar is open.") }
            guard let toolbar else { throw StudioError("Open the operator window to customize its toolbar.") }
            if visible, !toolbar.customizationPaletteIsRunning {
                toolbar.runCustomizationPalette(nil)
            } else if !visible, toolbar.customizationPaletteIsRunning,
                      let window = NSApp.windows.first(where: { $0.toolbar === toolbar }), let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
            return state()
        }
    }
}
/// Lets a button that lives outside the toolbar be Command-dragged onto it, as buttons inside the toolbar are
/// rearranged. Without Command held, clicks pass through to the button underneath.
struct ToolbarDragSource: NSViewRepresentable {
    let picture: () -> NSImage?
    let drop: (Int) -> Void

    func makeNSView(context: Context) -> DragView { DragView(picture: picture, drop: drop) }

    func updateNSView(_ view: DragView, context: Context) {
        view.picture = picture
        view.drop = drop
    }

    final class DragView: NSView, NSDraggingSource {
        private static let pasteboardType = NSPasteboard.PasteboardType("com.churchpolished.screens.toolbar-button")
        var picture: () -> NSImage?
        var drop: (Int) -> Void
        private var pressed: NSEvent?

        init(picture: @escaping () -> NSImage?, drop: @escaping (Int) -> Void) {
            self.picture = picture
            self.drop = drop
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSEvent.modifierFlags.contains(.command) ? super.hitTest(point) : nil
        }

        override func mouseDown(with event: NSEvent) { pressed = event }

        override func mouseUp(with event: NSEvent) { pressed = nil }

        override func mouseDragged(with event: NSEvent) {
            guard let pressed else { return }
            let start = pressed.locationInWindow
            guard hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3 else { return }
            self.pressed = nil
            let item = NSPasteboardItem()
            item.setString("toolbar-button", forType: Self.pasteboardType)
            let dragging = NSDraggingItem(pasteboardWriter: item)
            let image = picture() ?? NSImage(size: bounds.size)
            let size = image.size
            let origin = convert(start, from: nil)
            dragging.setDraggingFrame(NSRect(x: origin.x - size.width / 2, y: origin.y - size.height / 2,
                                             width: size.width, height: size.height), contents: image)
            beginDraggingSession(with: [dragging], event: pressed, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        // Over the toolbar the button stays where it is dropped; anywhere else it slides back to the panel.
        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            session.animatesToStartingPositionsOnCancelOrFail = ToolbarLayout.toolbarWindow(under: screenPoint) == nil
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if let index = ToolbarLayout.dropIndex(atScreenPoint: screenPoint) { drop(index) }
        }
    }
}
#else
import Combine
import SwiftUI

/// Whether Ask AI is in the toolbar. When an operator takes it out with Customize Toolbar, it waits at the foot of
/// the Display panel beside Send to instead, so it always has exactly one home (Jerry, December 2026).
@MainActor
final class ToolbarPresence: ObservableObject {
    static let shared = ToolbarPresence()
    @Published fileprivate(set) var askAIInToolbar = true
}

/// Which buttons the iPad toolbar shows and in what order, the same buttons and commands as the Mac's toolbar.
/// Customize Toolbar arranges them by hand, these commands do the same, and the iPad remembers the result.
@MainActor
final class ToolbarLayout: ObservableObject {
    static let shared = ToolbarLayout()

    /// A button an operator can place: the name commands use and the name Customize Toolbar shows.
    struct Entry {
        let name: String
        let title: String
        let symbol: String
    }

    static let entries: [Entry] = [
        Entry(name: "modes", title: "Workspace", symbol: "square.grid.2x2"),
        Entry(name: "playback", title: "Playback", symbol: "play.fill"),
        Entry(name: "layers", title: "Clear Layers", symbol: "xmark.circle.fill"),
        Entry(name: "live", title: "Live", symbol: "antenna.radiowaves.left.and.right"),
        Entry(name: "ask_ai", title: ChatAppSettings.toolbarTitle, symbol: "sparkles"),
        Entry(name: "flexible_space", title: "Flexible Space", symbol: "arrow.left.and.right"),
        Entry(name: "space", title: "Space", symbol: "space")
    ]
    static let defaultItems = ["modes", "playback", "layers", "live", "ask_ai"]
    /// The order a narrowing window gives buttons up to the overflow menu, as on the Mac: Ask AI first.
    static let overflowOrder = ["ask_ai", "live", "playback", "layers"]
    private static let key = "screens.toolbar.items"

    @Published private(set) var items: [String]
    /// Buttons a narrow window has moved into the » menu, where they still work.
    @Published var overflow: [String] = []
    /// Customize Toolbar is open.
    @Published fileprivate(set) var customizing = false
    /// The operator window's toolbar is showing.
    var hasToolbar = false

    private init() {
        let saved = ScreensPreferences.current.stringArray(forKey: Self.key) ?? Self.defaultItems
        items = saved.filter { name in Self.entries.contains { $0.name == name } }
        ToolbarPresence.shared.askAIInToolbar = items.contains("ask_ai")
    }

    static func isSpace(_ name: String) -> Bool { name == "flexible_space" || name == "space" }
    static func title(_ name: String) -> String { entries.first { $0.name == name }?.title ?? name }

    private func apply(_ next: [String]) {
        items = next
        ScreensPreferences.current.set(next, forKey: Self.key)
        ToolbarPresence.shared.askAIInToolbar = next.contains("ask_ai")
    }

    private func state() -> JSONRecord {
        let missing = Self.entries.filter { !Self.isSpace($0.name) && !items.contains($0.name) }.map(\.name)
        return ["items": items, "available": missing, "overflow": overflow, "default_items": Self.defaultItems,
                "customizing": customizing, "has_toolbar": hasToolbar, "ask_ai_in_display_panel": !ToolbarPresence.shared.askAIInToolbar]
    }

    /// Puts a button into the toolbar at this position, or moves it there if it is already in. Without a position it
    /// goes back to its standard place: after the buttons that come before it in the default arrangement.
    @discardableResult
    func add(_ name: String, at position: Int? = nil) -> Int {
        var placed = items.filter { $0 != name }
        let index: Int
        if let position {
            index = min(max(position, 0), placed.count)
        } else {
            let before = Self.defaultItems.prefix(while: { $0 != name })
            index = (placed.lastIndex(where: { before.contains($0) }) ?? -1) + 1
        }
        placed.insert(name, at: index)
        apply(placed)
        return index
    }

    static func register(in store: StudioStore) { shared.register(in: store) }

    private func register(in store: StudioStore) {
        let names = Self.entries.map(\.name)
        let layout = CommandField.structure([
            CommandField("items", "array", "The toolbar's buttons and spaces, left to right.", items: ["type": "string", "enum": names]),
            CommandField("available", "array", "Buttons that are not in the toolbar and can be added.", items: ["type": "string", "enum": names]),
            CommandField("overflow", "array", "Buttons in the toolbar that a narrow window has moved into its » menu, where they still work. Widening the window brings them back.", items: ["type": "string", "enum": names]),
            CommandField("default_items", "array", "The arrangement reset_toolbar_layout restores.", items: ["type": "string", "enum": names]),
            CommandField("customizing", "boolean", "Customize Toolbar is open."),
            CommandField("has_toolbar", "boolean", "The operator window's toolbar is installed. Without it, items shows the default arrangement."),
            CommandField("ask_ai_in_display_panel", "boolean", "Ask AI is out of the toolbar, so its button sits at the foot of the Display panel beside Send to. open_chat_app does what either button does.")
        ])
        store.registerNativeTool(name: "get_toolbar_layout", description: "Read which buttons the toolbar shows, in order, which can be added, and whether Customize Toolbar is open. modes is Run, Edit, Bible, Media, Themes and Controls; playback is the previous item, Next and next item buttons; layers is Clear All and the layer buttons; live opens the streaming and recording studio; ask_ai opens the chatbot, and moves to the foot of the Display panel when it is left out of the toolbar. In a narrow window Ask AI goes into the overflow menu first, then Live, then playback, then layers.",
                                 inputs: CommandField.structure([]), outputSchema: layout, readOnly: true) { [unowned self] _ in state() }
        store.registerNativeTool(name: "set_toolbar_layout", description: "Arrange the toolbar's buttons and spaces left to right, as Customize Toolbar does. Leave a button out to remove it. Each button can appear once; flexible_space and space can repeat. The iPad remembers the arrangement.",
                                 inputs: CommandField.structure([CommandField("items", "array", "Buttons and spaces, left to right.", items: ["type": "string", "enum": names])]),
                                 outputSchema: layout) { [unowned self] args in
            guard let requested = args["items"] as? [String] else { throw StudioError("List the toolbar's buttons in order.") }
            for name in requested where !names.contains(name) {
                throw StudioError("\(name) is not a toolbar button. Choose from \(names.joined(separator: ", ")).")
            }
            let buttons = requested.filter { !Self.isSpace($0) }
            if Set(buttons).count != buttons.count { throw StudioError("Place each toolbar button only once.") }
            apply(requested)
            return state()
        }
        let buttonNames = Self.entries.filter { !Self.isSpace($0.name) }.map(\.name)
        store.registerNativeTool(name: "add_toolbar_button", description: "Put one button into the toolbar, as choosing Move to Toolbar from Ask AI's menu at the foot of the Display panel does. A button already in the toolbar moves to the position. Without a position it returns to its standard place.",
                                 inputs: CommandField.structure([
                                    CommandField("item", "string", "The button to put in the toolbar.", choices: buttonNames),
                                    CommandField("position", "integer", "Where it goes, counted from 0 at the left of the toolbar's items as get_toolbar_layout lists them. Leave it out for the button's standard place.", required: false, min: 0)
                                 ]), outputSchema: layout) { [unowned self] args in
            guard let name = args["item"] as? String, buttonNames.contains(name) else {
                throw StudioError("Choose a toolbar button: \(buttonNames.joined(separator: ", ")).")
            }
            add(name, at: (args["position"] as? NSNumber)?.intValue)
            return state()
        }
        store.registerNativeTool(name: "reset_toolbar_layout", description: "Put the toolbar back to its standard arrangement, as Restore Default in Customize Toolbar does.",
                                 inputs: CommandField.structure([]), outputSchema: layout) { [unowned self] _ in
            apply(Self.defaultItems)
            return state()
        }
        store.registerNativeTool(name: "show_toolbar_customization", description: "Open or close Customize Toolbar, as View › Customize Toolbar… does. set_toolbar_layout makes the same changes without it.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Open Customize Toolbar.")]),
                                 outputSchema: layout) { [unowned self] args in
            guard let visible = args["visible"] as? Bool else { throw StudioError("Choose whether Customize Toolbar is open.") }
            customizing = visible
            return state()
        }
    }
}
#endif
