#if os(macOS)
import AppKit
import SwiftUI

/// Installs the operator controls on the window that actually hosts the workspace.
struct MacWorkspaceToolbar: NSViewRepresentable {
    /// Observed so the layer buttons in the toolbar follow what is live.
    @ObservedObject var store: StudioStore
    let showsClock: Bool
    private let brandSize = OperatorAppearance.shared.number(.toolbarBrandSize)
    private let clockSize = OperatorAppearance.shared.number(.toolbarClockSize)
    private let titleFont = OperatorAppearance.shared.titleFont
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var chat = ChatAppSettings.shared
    @ObservedObject private var showWorkspace = ShowWorkspace.shared

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    func makeNSView(context: Context) -> WindowAnchor {
        let anchor = WindowAnchor()
        anchor.didAttach = { [weak coordinator = context.coordinator] in coordinator?.attach(to: $0) }
        return anchor
    }

    func updateNSView(_ anchor: WindowAnchor, context: Context) {
        context.coordinator.update(showsClock: showsClock, brandSize: brandSize, clockSize: clockSize, titleFont: titleFont)
        if let window = anchor.window { context.coordinator.attach(to: window) }
    }

    static func dismantleNSView(_ anchor: WindowAnchor, coordinator: Coordinator) {
        anchor.didAttach = nil
        coordinator.detach()
    }

    final class WindowAnchor: NSView {
        var didAttach: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { didAttach?(window) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSToolbarDelegate, NSMenuDelegate, NSPopoverDelegate {
        private typealias ID = NSToolbarItem.Identifier
        private static let modesID = ToolbarLayout.modes
        private static let broadcastID = ToolbarLayout.live
        private static let chatID = ToolbarLayout.askAI
        private static let moreID = ID("workspace-options")
        /// Trial on native-sidebar: the live strip's controls sit in the toolbar, so the window has one row.
        private static let transportID = ToolbarLayout.playback
        /// Clear All and the layer buttons, in one shared pill.
        private static let layersID = ToolbarLayout.layers
        private static let transportActions: [PlaybackAction] = [.previousItem, .nextSlide, .nextItem]
        /// Prev, Next and Fwd (Jerry, December 2026). The pill gives each button the width of its
        /// longest caption, so none is longer than Next. The outer buttons' tooltips say they go to the first slide of
        /// the previous or next service item.
        private static let transportLabels = ["Prev", "Next", "Fwd"]
        /// The layer buttons: Clear All, then each live layer. A Camera layer will take the room Stage leaves when
        /// stage displays simply follow the service.
        private static let layerTitles = ["Clear All"] + LiveChannel.allCases.map(\.title)
        /// The captions under the layer buttons. A shared pill gives every button the width of its longest caption,
        /// so Announcements is shortened here; its tooltip and the commands keep the full name.
        private static let layerCaptions = layerTitles.map { $0 == LiveChannel.announcement.title ? "Announce" : $0 }
        private static let layerSymbols = ["xmark.circle.fill"] + LiveChannel.allCases.map(\.symbol)
        private static let transportSymbols = ["backward.fill", "play.fill", "forward.fill"]

        private enum Mode: String, CaseIterable {
            case run = "Run", edit = "Edit", bible = "Bible", media = "Media", themes = "Themes", controls = "Controls"
            var identifier: String { "workspace-" + rawValue.lowercased() }
            var symbol: String {
                switch self {
                case .run: "play.fill"
                case .edit: "pencil"
                case .bible: "book"
                case .media: "photo.on.rectangle"
                case .themes: "swatchpalette"
                case .controls: "slider.horizontal.3"
                }
            }

            @MainActor
            var isActive: Bool {
                let desk = DeskNavigation.shared
                switch self {
                case .run: return desk.destination == .run && desk.form == nil && desk.composer == nil
                case .edit: return desk.destination == .edit && desk.form == nil
                case .bible: return desk.destination == .bible
                case .media: return desk.mediaOpen
                case .themes: return desk.themeBrowserOpen || (desk.destination == .themes && desk.form == nil)
                case .controls: return ShowWorkspace.shared.drawerOpen
                }
            }
        }

        private let store: StudioStore
        private weak var window: NSWindow?
        private var originalTitleVisibility: NSWindow.TitleVisibility = .visible
        private var originalTitlebarTransparency = false
        private var addedFullSizeContent = false
        private var showsClock = false
        private var brandSize = OperatorAppearance.shared.number(.toolbarBrandSize)
        private var clockSize = OperatorAppearance.shared.number(.toolbarClockSize)
        private var titleFont = OperatorAppearance.shared.titleFont
        private var titleAccessory: TitlebarReadout?
        private var clockAccessory: TitlebarReadout?
        /// Coming Up sits as plain text beside the clock, outside the toolbar's glass (trial on native-sidebar).
        private var comingUpAccessory: ComingUpReadout?
        private var themePopover: NSPopover?
        private var themePopoverClosed = Date.distantPast
        /// What each layer segment last showed, so images are only replaced when something changes.
        private var layerStates: [Bool] = []
        private var layerOutputID: String?
        private var liveTimer: Timer?
        /// The tooltip and color the Live button last drew, so its picture is only replaced when the stream changes.
        private var liveDrawn: String?
        private lazy var toolbar: NSToolbar = {
            let bar = NSToolbar(identifier: "Screens.OperatorToolbar")
            bar.delegate = self
            bar.displayMode = .iconAndLabel
            if #available(macOS 15.0, iOS 18.0, *) { bar.allowsDisplayModeCustomization = false }
            // Right-click › Customize Toolbar lets a church drag buttons in, out or into a new order, and the Mac
            // remembers the arrangement. Every button keeps its name: there is no icon-only choice.
            bar.allowsUserCustomization = true
            bar.autosavesConfiguration = true
            ToolbarLayout.toolbar = bar
            return bar
        }()

        init(store: StudioStore) { self.store = store }

        func attach(to newWindow: NSWindow) {
            if window !== newWindow { detach() }
            guard newWindow.toolbar !== toolbar else { return }
            window = newWindow
            originalTitleVisibility = newWindow.titleVisibility
            // The built-in unified title expands to fill the leading side of the toolbar.
            // A fixed-size title leaves the flexible space between the modes and utilities.
            newWindow.titleVisibility = .hidden
            newWindow.toolbarStyle = .unified
            // The workspace backdrop continues behind the toolbar so its glass controls
            // and the floating panels share one surface.
            originalTitlebarTransparency = newWindow.titlebarAppearsTransparent
            newWindow.titlebarAppearsTransparent = true
            addedFullSizeContent = !newWindow.styleMask.contains(.fullSizeContentView)
            newWindow.styleMask.insert(.fullSizeContentView)
            newWindow.toolbar = toolbar
            updateReadouts()
            refresh()
            // A layer can stop being live with no edit, such as media finishing, so the layers check each second.
            if liveTimer == nil {
                let timer = Timer(timeInterval: 1, target: self, selector: #selector(refreshLive), userInfo: nil, repeats: true)
                RunLoop.main.add(timer, forMode: .common)
                liveTimer = timer
            }
        }

        func detach() {
            liveTimer?.invalidate()
            liveTimer = nil
            themePopover?.close()
            remove(titleAccessory)
            remove(clockAccessory)
            remove(comingUpAccessory)
            titleAccessory = nil
            clockAccessory = nil
            comingUpAccessory = nil
            if window?.toolbar === toolbar {
                window?.toolbar = nil
                window?.titleVisibility = originalTitleVisibility
                window?.titlebarAppearsTransparent = originalTitlebarTransparency
                if addedFullSizeContent { window?.styleMask.remove(.fullSizeContentView) }
            }
            window = nil
        }

        func update(showsClock: Bool, brandSize: CGFloat, clockSize: CGFloat, titleFont: OperatorAppearance.TitleFont) {
            self.showsClock = showsClock
            self.brandSize = brandSize
            self.clockSize = clockSize
            self.titleFont = titleFont
            guard window != nil else { return }
            updateReadouts()
            refresh()
        }

        private func updateReadouts() {
            guard let window else { return }
            let brandFont = titleFont.nativeFont(size: brandSize)
            if let titleAccessory {
                titleAccessory.update(font: brandFont)
            } else {
                let accessory = TitlebarReadout(.brand(window.title), font: brandFont)
                window.addTitlebarAccessoryViewController(accessory)
                titleAccessory = accessory
            }

            if showsClock {
                let timeFont = NSFont.monospacedDigitSystemFont(ofSize: clockSize, weight: .medium)
                if let clockAccessory {
                    clockAccessory.update(font: timeFont)
                } else {
                    let accessory = TitlebarReadout(.clock, font: timeFont)
                    window.addTitlebarAccessoryViewController(accessory)
                    clockAccessory = accessory
                }
                // Coming Up moved to the foot of the service sidebar so the live controls fit in the toolbar.
            } else {
                remove(clockAccessory)
                clockAccessory = nil
                remove(comingUpAccessory)
                comingUpAccessory = nil
            }
        }

        private func remove(_ accessory: NSTitlebarAccessoryViewController?) {
            guard let window, let accessory,
                  let index = window.titlebarAccessoryViewControllers.firstIndex(of: accessory) else { return }
            window.removeTitlebarAccessoryViewController(at: index)
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            // No More button: each of its actions has a home in the toolbar, the action bar, Settings or the menu bar.
            // A flexible space between each group shares the spare room out evenly. The clock moved to the foot
            // of the sidebar, so the layers have room for their names. The sidebar opens and closes from
            // View › Show Sidebar, as in Music and TV, so the live controls keep the room a button would take.
            ToolbarLayout.allowedIdentifiers
        }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            ToolbarLayout.defaultIdentifiers
        }

        // Customize Toolbar and set_toolbar_layout rebuild the items they add, so their live state is drawn again.
        func toolbarWillAddItem(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }

        // Taking Ask AI out of the toolbar brings its button to the foot of the Display panel.
        func toolbarDidRemoveItem(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }

        /// Which button a narrowing window keeps longest, in Jerry's order: the modes, then the layers, then the
        /// transport, then Live. Ask AI goes into the overflow menu first, since some churches are wary of AI.
        private static let modesPriority = NSToolbarItem.VisibilityPriority(rawValue: NSToolbarItem.VisibilityPriority.high.rawValue + 500)
        private static let layersPriority = NSToolbarItem.VisibilityPriority.high
        private static let transportPriority = NSToolbarItem.VisibilityPriority.standard
        private static let livePriority = NSToolbarItem.VisibilityPriority(rawValue: NSToolbarItem.VisibilityPriority.low.rawValue + 500)
        private static let chatPriority = NSToolbarItem.VisibilityPriority.low

        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                     willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
            let item = makeItem(id)
            // Customize Toolbar names each button by its palette label.
            if let item, let title = ToolbarLayout.paletteTitle(for: id) { item.paletteLabel = title }
            return item
        }

        private func makeItem(_ id: ID) -> NSToolbarItem? {
            switch id {
            case Self.modesID:
                return modeGroup()
            case Self.broadcastID:
                // Live and Ask AI are separate buttons, so Ask AI can leave the toolbar on its own.
                let item = button(id, Self.liveTitle, "antenna.radiowaves.left.and.right", #selector(openBroadcast))
                item.visibilityPriority = Self.livePriority
                liveDrawn = nil
                return item
            case Self.chatID:
                let item = button(id, ChatAppSettings.toolbarTitle, "sparkles", #selector(openChat))
                item.toolTip = ChatAppSettings.shared.toolbarHelp
                item.visibilityPriority = Self.chatPriority
                return item
            case Self.transportID:
                return transportGroup()
            case Self.layersID:
                return layerGroup()
            case Self.moreID:
                let item = NSMenuToolbarItem(itemIdentifier: id)
                item.label = "More"
                item.toolTip = "More actions"
                item.image = Self.symbol("ellipsis", "More actions")
                item.isBordered = true
                item.showsIndicator = false
                item.menu = makeMoreMenu()
                return item
            default: return nil
            }
        }

        private func button(_ id: ID, _ title: String, _ symbol: String, _ action: Selector) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = title
            item.toolTip = title
            item.image = Self.symbol(symbol, title)
            item.isBordered = true
            item.target = self
            item.action = action
            return item
        }

        private static func symbol(_ name: String, _ description: String) -> NSImage {
            NSImage(systemSymbolName: name, accessibilityDescription: description) ?? NSImage()
        }

        /// A symbol drawn in one color. A shared pill draws every symbol, even a tinted one, in gray, so the colored
        /// copy is a finished picture: red marks a live layer, blue marks Next. Painting over the symbol keeps its
        /// cut-outs, such as the X in Clear All.
        private static func colored(_ image: NSImage, _ color: NSColor) -> NSImage {
            let drawn = NSImage(size: image.size, flipped: false) { rect in
                image.draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            drawn.isTemplate = false
            drawn.accessibilityDescription = image.accessibilityDescription
            return drawn
        }

        private func modeGroup() -> NSToolbarItemGroup {
            let modes = Mode.allCases
            let group = NSToolbarItemGroup(itemIdentifier: Self.modesID,
                                           images: modes.map { Self.symbol($0.symbol, $0.rawValue) },
                                           selectionMode: .selectAny, labels: modes.map(\.rawValue),
                                           target: self, action: #selector(changeMode(_:)))
            group.controlRepresentation = .expanded
            group.visibilityPriority = Self.modesPriority
            let menu = NSMenu(title: "Workspace")
            for (index, mode) in modes.enumerated() {
                let option = NSMenuItem(title: mode.rawValue, action: #selector(chooseModeFromMenu(_:)), keyEquivalent: "")
                option.target = self
                option.tag = index
                option.image = Self.symbol(mode.symbol, mode.rawValue)
                menu.addItem(option)
                group.setSelected(mode.isActive, at: index)
            }
            menu.delegate = self
            let overflow = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            overflow.submenu = menu
            group.menuFormRepresentation = overflow
            return group
        }

        private func refresh() {
            syncThemeBrowser()
            ToolbarPresence.shared.update(from: toolbar)
            for item in toolbar.items {
                switch item.itemIdentifier {
                case Self.modesID:
                    guard let group = item as? NSToolbarItemGroup else { continue }
                    syncModes(group)
                case Self.broadcastID:
                    updateLive(item)
                    item.view?.setAccessibilityIdentifier(Self.broadcastID.rawValue)
                case Self.chatID:
                    if item.toolTip != ChatAppSettings.shared.toolbarHelp { item.toolTip = ChatAppSettings.shared.toolbarHelp }
                    item.view?.setAccessibilityIdentifier(Self.chatID.rawValue)
                default: break
                }
            }
            refreshLive()
        }

        // MARK: Live controls in the toolbar

        /// First slide of the previous service item, Next, and first slide of the next service item.
        private func transportGroup() -> NSToolbarItemGroup {
            let images = zip(Self.transportSymbols, Self.transportActions).map { symbol, action in
                let image = Self.symbol(symbol, action.menuTitle)
                return action == .nextSlide
                    ? Self.colored(image, NSColor(Desk.accent)) : image
            }
            let group = NSToolbarItemGroup(itemIdentifier: Self.transportID, images: images, selectionMode: .momentary,
                                           labels: Self.transportLabels, target: self, action: #selector(useTransport(_:)))
            group.controlRepresentation = .expanded
            group.visibilityPriority = Self.transportPriority
            group.autovalidates = false
            group.subitems.forEach { $0.autovalidates = false }
            for (index, action) in Self.transportActions.enumerated() { group.subitems[index].toolTip = action.menuTitle }
            return group
        }

        /// Clear All and the layers in one shared pill, each named underneath. The pill gives every button the same
        /// width, so the names line up under their buttons. A narrowing window keeps it after Ask AI and the
        /// transport have gone. The buttons act on the selected display, which the operator picks by clicking its
        /// name in the Display panel (or Displays › Target Display); their tooltips name it.
        private func layerGroup() -> NSToolbarItemGroup {
            let images = zip(Self.layerSymbols, Self.layerTitles).map { Self.symbol($0, $1) }
            let group = NSToolbarItemGroup(itemIdentifier: Self.layersID, images: images, selectionMode: .momentary,
                                           labels: Self.layerCaptions, target: self, action: #selector(useLayer(_:)))
            group.controlRepresentation = .expanded
            group.visibilityPriority = Self.layersPriority
            group.autovalidates = false
            group.subitems.forEach { $0.autovalidates = false }
            layerStates = []
            return group
        }

        /// The first button is Clear All; each of the rest clears one layer.
        @objc private func useLayer(_ sender: Any) {
            guard let group = toolbar.items.first(where: { $0.itemIdentifier == Self.layersID }) as? NSToolbarItemGroup else { return }
            clear(at: group.selectedIndex)
        }

        @objc private func useTransport(_ sender: Any) {
            guard let group = toolbar.items.first(where: { $0.itemIdentifier == Self.transportID }) as? NSToolbarItemGroup,
                  Self.transportActions.indices.contains(group.selectedIndex) else { return }
            run("step_workspace_playback", ["action": Self.transportActions[group.selectedIndex].rawValue])
        }

        private func clear(at index: Int) {
            guard let output = store.selectedOutput else { return }
            if index == 0 { run("clear_output", ["output_id": output.id]) }
            else if LiveChannel.allCases.indices.contains(index - 1) {
                run("clear_output_channel", ["output_id": output.id, "channel": LiveChannel.allCases[index - 1].rawValue])
            }
        }

        /// A live layer is red and clears in one click; an empty one is gray and disabled, as in the live strip.
        @objc private func refreshLive() {
            let output = store.selectedOutput
            for item in toolbar.items {
                guard let group = item as? NSToolbarItemGroup else { continue }
                if group.itemIdentifier == Self.transportID {
                    identify(group, segments: ["previous-item", "primary-playback", "next-item"])
                    for (index, sub) in group.subitems.enumerated() where sub.isEnabled != (output != nil) {
                        sub.isEnabled = output != nil
                        (group.view as? NSSegmentedControl)?.setEnabled(output != nil, forSegment: index)
                    }
                }
            }
            refreshLayers(for: output)
        }

        /// A live layer is red and clears in one click; an empty one is gray and disabled.
        private func refreshLayers(for output: StudioOutput?) {
            let states = [output?.canClearAll(at: .now) == true] + LiveChannel.allCases.map { output?.isActive($0) == true }
            guard states != layerStates || output?.id != layerOutputID else { return }
            let name = output?.name ?? "the selected display"
            guard let group = toolbar.items.first(where: { $0.itemIdentifier == Self.layersID }) as? NSToolbarItemGroup else { return }
            for (index, item) in group.subitems.enumerated() where states.indices.contains(index) {
                let tip = (index == 0 ? "Clear every layer on " : "Clear \(Self.layerTitles[index]) on ") + name
                let symbol = Self.symbol(Self.layerSymbols[index], tip)
                item.image = states[index] ? Self.colored(symbol, NSColor(Desk.live)) : symbol
                item.isEnabled = states[index]
                item.toolTip = tip
            }
            identify(group, segments: ["clear-selected-output"]
                     + LiveChannel.allCases.map { "channel-" + $0.rawValue })
            layerStates = states
            layerOutputID = output?.id
        }

        private func identify(_ group: NSToolbarItemGroup, segments identifiers: [String]) {
            group.view?.setAccessibilityIdentifier(group.itemIdentifier.rawValue)
            if let segments = group.view?.accessibilityChildren(), segments.count == identifiers.count {
                for (child, identifier) in zip(segments, identifiers) {
                    guard let element = child as? NSAccessibilityProtocol, element.accessibilityIdentifier() != identifier else { continue }
                    element.setAccessibilityIdentifier(identifier)
                }
            }
        }

        private func setToolTip(_ tip: String, on group: NSToolbarItemGroup, at index: Int) {
            if group.subitems[index].toolTip != tip { group.subitems[index].toolTip = tip }
            (group.view as? NSSegmentedControl)?.setToolTip(tip, forSegment: index)
        }

        private func syncModes(_ group: NSToolbarItemGroup) {
            let modes = Mode.allCases
            identify(group, segments: modes.map(\.identifier))
            for (index, mode) in modes.enumerated() where group.isSelected(at: index) != mode.isActive {
                group.setSelected(mode.isActive, at: index)
            }
        }

        @objc private func changeMode(_ sender: Any) {
            guard let group = toolbar.items.first(where: { $0.itemIdentifier == Self.modesID }) as? NSToolbarItemGroup else { return }
            // Media can stay selected alongside Run or Edit. AppKit toggles just the pressed segment.
            if let index = Mode.allCases.indices.first(where: { group.isSelected(at: $0) != Mode.allCases[$0].isActive }) {
                activate(Mode.allCases[index])
            }
            syncModes(group)
        }

        @objc private func chooseModeFromMenu(_ sender: NSMenuItem) {
            activate(Mode.allCases[sender.tag])
        }

        private func activate(_ mode: Mode) {
            switch mode {
            case .run: open(.run)
            case .edit: open(.edit)
            case .bible: open(.bible)
            case .media: run("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen])
            case .themes:
                // Pressing the button while its pop-up is open has already dismissed it.
                let justClosed = Date().timeIntervalSince(themePopoverClosed) < 0.35
                run("show_theme_browser", ["visible": !DeskNavigation.shared.themeBrowserOpen && !justClosed])
            // Opens the drawer of macros, timers, messages, overlays and music, as the live bar's button did.
            case .controls: run("toggle_controls_drawer", [:])
            }
        }

        /// The Themes pop-up follows the shared navigation state, so its button and a command open the same thing.
        private func syncThemeBrowser() {
            guard DeskNavigation.shared.themeBrowserOpen else {
                themePopover?.close()
                return
            }
            guard themePopover?.isShown != true, let window, window.isVisible,
                  let group = toolbar.items.first(where: { $0.itemIdentifier == Self.modesID }) as? NSToolbarItemGroup,
                  let index = Mode.allCases.firstIndex(of: .themes) else { return }
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            popover.appearance = NSAppearance(named: .darkAqua)
            let content = ThemeBrowser(store: store)
                .frame(width: ThemeBrowser.size.width, height: ThemeBrowser.size.height)
                .preferredColorScheme(.dark)
            popover.contentViewController = NSHostingController(rootView: content)
            popover.contentSize = ThemeBrowser.size
            themePopover = popover
            // A segmented group has no view of its own to anchor to. Its segments are toolbar items.
            popover.show(relativeTo: group.subitems.indices.contains(index) ? group.subitems[index] : group)
        }

        func popoverDidClose(_ notification: Notification) {
            guard notification.object as? NSPopover === themePopover else { return }
            themePopover = nil
            themePopoverClosed = Date()
            if DeskNavigation.shared.themeBrowserOpen { run("show_theme_browser", ["visible": false]) }
        }

        /// The name under the streaming and recording button, as in ProPresenter's toolbar.
        private static let liveTitle = "Live"

        /// The Live button keeps its short name whatever the stream is doing. The stream's state shows in the picture's
        /// color, a recording in a red record picture, and both in the tooltip.
        private func updateLive(_ item: NSToolbarItem) {
            let state = OtherMac.shared.broadcastState, recording = OtherMac.shared.recording
            let tip = "Stream and record — " + state.rawValue + (recording ? ", recording" : "")
            let color: NSColor? = recording ? NSColor(Desk.live) : (state == .offline ? nil : NSColor(state.tint))
            let drawn = tip + (color?.description ?? "")
            guard liveDrawn != drawn else { return }
            let symbol = Self.symbol(recording ? "record.circle.fill" : "antenna.radiowaves.left.and.right", Self.liveTitle)
            item.image = color.flatMap { symbol.withSymbolConfiguration(.init(paletteColors: [$0])) } ?? symbol
            item.toolTip = tip
            liveDrawn = drawn
        }

        private func makeMoreMenu() -> NSMenu {
            let menu = NSMenu(title: "More")
            menu.autoenablesItems = false
            menu.delegate = self
            for section in WorkspaceMenuAction.sections {
                if !menu.items.isEmpty { menu.addItem(.separator()) }
                for action in section {
                    let item = NSMenuItem(title: action.title, action: #selector(performMore(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = action
                    item.identifier = NSUserInterfaceItemIdentifier(action.identifier)
                    item.image = Self.symbol(action.symbol, action.title)
                    menu.addItem(item)
                }
            }
            return menu
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            for item in menu.items {
                if let action = item.representedObject as? WorkspaceMenuAction {
                    item.isEnabled = action.isEnabled(in: store)
                } else if item.action == #selector(chooseModeFromMenu(_:)) {
                    item.state = Mode.allCases[item.tag].isActive ? .on : .off
                }
            }
        }

        @objc private func performMore(_ item: NSMenuItem) {
            guard let action = item.representedObject as? WorkspaceMenuAction, action.isEnabled(in: store) else { return }
            action.perform(in: store)
        }

        @objc private func openChat() { ChatAppSettings.shared.launchFromToolbar(store: store) }
        @objc private func openBroadcast() { open(.broadcast) }
        private func open(_ destination: DeskDestination) { run("open_workspace_view", ["view": destination.rawValue]) }
        private func run(_ command: String, _ arguments: JSONRecord) {
            do { try store.perform(command, arguments) }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
    }
}

private extension OperatorAppearance.TitleFont {
    func nativeFont(size: CGFloat) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: .semibold)
        switch self {
        case .avenirNext:
            return NSFont(name: "AvenirNext-DemiBold", size: size) ?? system
        case .system:
            return system
        case .rounded:
            return system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        }
    }
}

/// A leading/trailing accessory spans the full icon-and-caption row. A standard toolbar
/// item's custom view only receives the icon row and would place these readouts too high.
@MainActor
/// Coming Up as plain text in the title bar beside the clock. It runs the same commands as the live bar's pill did.
private final class ComingUpReadout: NSTitlebarAccessoryViewController {
    private let host: NSHostingView<AnyView>
    private var timer: Timer?

    init(store: StudioStore) {
        let strip = ComingUpStrip(store: store, plain: true) { command, arguments in
            store.dispatch(command, arguments) { ServiceFiles.shared.issue = $0.localizedDescription }
        }
        host = NSHostingView(rootView: AnyView(strip.foregroundStyle(Desk.primary).tint(Desk.accent).environment(\.colorScheme, .dark)))
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .trailing
        view = NSView()
        view.identifier = .init("workspace-coming-up")
        host.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        sizeToContent()
    }

    required init?(coder: NSCoder) { nil }

    /// The countdown changes width as it ticks and disappears when nothing is scheduled, so the width follows it.
    private func sizeToContent() {
        let fitting = host.fittingSize.width
        let width = fitting > 1 ? ceil(fitting) + 6 : 0
        if view.frame.width != width { view.setFrameSize(.init(width: width, height: view.frame.height)) }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        timer?.invalidate()
        timer = nil
    }

    @objc private func tick() { sizeToContent() }
}

private final class TitlebarReadout: NSTitlebarAccessoryViewController {
    enum Kind { case brand(String), clock }
    private let kind: Kind
    private let stack = NSStackView()
    private let label = NSTextField(labelWithString: "")
    private var mark: NSHostingView<ScreenMark>?
    private var timer: Timer?

    init(_ kind: Kind, font: NSFont) {
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
        view = NSView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byClipping
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        switch kind {
        case .brand(let title):
            layoutAttribute = .leading
            view.identifier = .init("workspace-title")
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 14)
            label.stringValue = title
            let image = NSHostingView(rootView: ScreenMark())
            stack.addArrangedSubview(image)
            mark = image
        case .clock:
            layoutAttribute = .trailing
            view.identifier = .init("workspace-clock")
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 10)
            label.setAccessibilityLabel("Clock")
            label.textColor = .secondaryLabelColor
            label.stringValue = OperatorClock.text(at: .now)
            let divider = NSBox()
            divider.boxType = .separator
            divider.identifier = .init("workspace-clock-divider")
            divider.setAccessibilityElement(false)
            divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
            divider.heightAnchor.constraint(equalToConstant: 19).isActive = true
            stack.addArrangedSubview(divider)
            stack.spacing = 10
        }
        view.setAccessibilityIdentifier(view.identifier?.rawValue)
        stack.addArrangedSubview(label)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        update(font: font)
    }

    required init?(coder: NSCoder) { nil }

    func update(font: NSFont) {
        guard label.font != font else { return }
        label.font = font
        if let mark { mark.rootView = ScreenMark(width: (font.pointSize * 1.35).rounded()) }
        sizeToContent()
    }

    private func sizeToContent() {
        // AppKit supplies the height of a horizontal accessory; its width is ours to set.
        let width = ceil(stack.fittingSize.width)
        if view.frame.width != width { view.setFrameSize(.init(width: width, height: view.frame.height)) }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        guard case .clock = kind, timer == nil else { return }
        updateTime()
        let nextSecond = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) + 1)
        let timer = Timer(fireAt: nextSecond, interval: 1, target: self, selector: #selector(updateTime), userInfo: nil, repeats: true)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        timer?.invalidate()
        timer = nil
    }

    @objc private func updateTime() {
        label.stringValue = OperatorClock.text(at: .now)
        sizeToContent()
    }
}
#endif
