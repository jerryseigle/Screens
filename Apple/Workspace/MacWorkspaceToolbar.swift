#if os(macOS)
import AppKit
import SwiftUI

/// Installs the operator controls on the window that actually hosts the workspace.
struct MacWorkspaceToolbar: NSViewRepresentable {
    let store: StudioStore
    let showsSidebarToggle: Bool
    let showsClock: Bool
    private let brandSize = OperatorAppearance.shared.number(.toolbarBrandSize)
    private let clockSize = OperatorAppearance.shared.number(.toolbarClockSize)
    private let titleFont = OperatorAppearance.shared.titleFont
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var chat = ChatAppSettings.shared

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    func makeNSView(context: Context) -> WindowAnchor {
        let anchor = WindowAnchor()
        anchor.didAttach = { [weak coordinator = context.coordinator] in coordinator?.attach(to: $0) }
        return anchor
    }

    func updateNSView(_ anchor: WindowAnchor, context: Context) {
        context.coordinator.update(showsSidebarToggle: showsSidebarToggle, showsClock: showsClock,
                                   brandSize: brandSize, clockSize: clockSize, titleFont: titleFont)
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
        private static let sidebarID = ID("workspace-sidebar")
        private static let modesID = ID("workspace-modes")
        private static let broadcastID = ID("workspace-broadcast")
        private static let chatID = ID("workspace-chat")
        private static let moreID = ID("workspace-options")
        /// Broadcast and Ask AI share one segmented group, like the modes on the leading side.
        /// As separate items their spacing followed the width of each caption.
        private static let utilitiesID = ID("workspace-utilities")

        private enum Mode: String, CaseIterable {
            case run = "Run", edit = "Edit", bible = "Bible", media = "Media", themes = "Themes"
            var identifier: String { "workspace-" + rawValue.lowercased() }
            var symbol: String {
                switch self {
                case .run: "play.fill"
                case .edit: "pencil"
                case .bible: "book"
                case .media: "photo.on.rectangle"
                case .themes: "swatchpalette"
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
                }
            }
        }

        private let store: StudioStore
        private weak var window: NSWindow?
        private var originalTitleVisibility: NSWindow.TitleVisibility = .visible
        private var originalTitlebarTransparency = false
        private var addedFullSizeContent = false
        private var showsSidebarToggle = false
        private var showsClock = false
        private var brandSize = OperatorAppearance.shared.number(.toolbarBrandSize)
        private var clockSize = OperatorAppearance.shared.number(.toolbarClockSize)
        private var titleFont = OperatorAppearance.shared.titleFont
        private var titleAccessory: TitlebarReadout?
        private var clockAccessory: TitlebarReadout?
        private var broadcastColor: NSColor?
        private var themePopover: NSPopover?
        private var themePopoverClosed = Date.distantPast
        private lazy var toolbar: NSToolbar = {
            let bar = NSToolbar(identifier: "Screens.OperatorToolbar")
            bar.delegate = self
            bar.displayMode = .iconAndLabel
            if #available(macOS 15.0, *) { bar.allowsDisplayModeCustomization = false }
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
        }

        func detach() {
            themePopover?.close()
            remove(titleAccessory)
            remove(clockAccessory)
            titleAccessory = nil
            clockAccessory = nil
            if window?.toolbar === toolbar {
                window?.toolbar = nil
                window?.titleVisibility = originalTitleVisibility
                window?.titlebarAppearsTransparent = originalTitlebarTransparency
                if addedFullSizeContent { window?.styleMask.remove(.fullSizeContentView) }
            }
            window = nil
        }

        func update(showsSidebarToggle: Bool, showsClock: Bool, brandSize: CGFloat, clockSize: CGFloat,
                    titleFont: OperatorAppearance.TitleFont) {
            self.showsSidebarToggle = showsSidebarToggle
            self.showsClock = showsClock
            self.brandSize = brandSize
            self.clockSize = clockSize
            self.titleFont = titleFont
            guard window != nil else { return }
            updatePresence(Self.sidebarID, visible: showsSidebarToggle)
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
            } else {
                remove(clockAccessory)
                clockAccessory = nil
            }
        }

        private func remove(_ accessory: TitlebarReadout?) {
            guard let window, let accessory,
                  let index = window.titlebarAccessoryViewControllers.firstIndex(of: accessory) else { return }
            window.removeTitlebarAccessoryViewController(at: index)
        }

        private func updatePresence(_ id: ID, visible: Bool) {
            if let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == id }) {
                if !visible { toolbar.removeItem(at: index) }
            } else if visible, let index = toolbarDefaultItemIdentifiers(toolbar).firstIndex(of: id) {
                toolbar.insertItem(withItemIdentifier: id, at: index)
            }
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            // No More button: each of its actions has a home in the toolbar, the action bar, Settings or the menu bar.
            [Self.modesID, Self.sidebarID, .flexibleSpace, Self.utilitiesID]
        }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarAllowedItemIdentifiers(toolbar).filter {
                $0 != Self.sidebarID || showsSidebarToggle
            }
        }

        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                     willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
            switch id {
            case Self.sidebarID:
                return button(id, "Sidebar", "sidebar.left", #selector(toggleSidebar))
            case Self.modesID:
                return modeGroup()
            case Self.utilitiesID:
                return utilityGroup()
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

        private func modeGroup() -> NSToolbarItemGroup {
            let modes = Mode.allCases
            let group = NSToolbarItemGroup(itemIdentifier: Self.modesID,
                                           images: modes.map { Self.symbol($0.symbol, $0.rawValue) },
                                           selectionMode: .selectAny, labels: modes.map(\.rawValue),
                                           target: self, action: #selector(changeMode(_:)))
            group.controlRepresentation = .expanded
            group.visibilityPriority = .high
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
            for item in toolbar.items {
                switch item.itemIdentifier {
                case Self.modesID:
                    guard let group = item as? NSToolbarItemGroup else { continue }
                    syncModes(group)
                case Self.utilitiesID:
                    guard let group = item as? NSToolbarItemGroup, group.subitems.count == 2 else { continue }
                    identify(group, segments: [Self.broadcastID.rawValue, Self.chatID.rawValue])
                    updateBroadcast(group.subitems[0], in: group)
                    setToolTip(ChatAppSettings.shared.toolbarHelp, on: group, at: 1)
                case Self.sidebarID:
                    item.toolTip = DeskNavigation.shared.serviceOnly ? "Show displays" : "Show service sidebar"
                default: break
                }
            }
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

        private func utilityGroup() -> NSToolbarItemGroup {
            let titles = ["Broadcast", ChatAppSettings.toolbarTitle]
            let symbols = ["antenna.radiowaves.left.and.right", "sparkles"]
            let group = NSToolbarItemGroup(itemIdentifier: Self.utilitiesID,
                                           images: zip(symbols, titles).map { Self.symbol($0, $1) },
                                           selectionMode: .momentary, labels: titles,
                                           target: self, action: #selector(useUtility(_:)))
            group.controlRepresentation = .expanded
            group.visibilityPriority = .high
            // A narrow window folds the group into the toolbar's overflow menu.
            let menu = NSMenu(title: "Broadcast and Ask AI")
            for (index, title) in titles.enumerated() {
                let option = NSMenuItem(title: title, action: #selector(chooseUtilityFromMenu(_:)), keyEquivalent: "")
                option.target = self
                option.tag = index
                option.image = Self.symbol(symbols[index], title)
                menu.addItem(option)
            }
            let overflow = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            overflow.submenu = menu
            group.menuFormRepresentation = overflow
            return group
        }

        @objc private func useUtility(_ sender: Any) {
            guard let group = toolbar.items.first(where: { $0.itemIdentifier == Self.utilitiesID }) as? NSToolbarItemGroup else { return }
            if group.selectedIndex == 0 { openBroadcast() } else if group.selectedIndex == 1 { openChat() }
        }

        @objc private func chooseUtilityFromMenu(_ sender: NSMenuItem) {
            if sender.tag == 0 { openBroadcast() } else { openChat() }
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

        private func updateBroadcast(_ item: NSToolbarItem, in group: NSToolbarItemGroup) {
            let broadcast = BroadcastCoordinator.shared
            let title = broadcast.state == .offline ? "Broadcast" : broadcast.state.rawValue
            let label = broadcast.recording ? "\(title) · REC" : title
            let tip = "Broadcast studio — " + broadcast.state.rawValue + (broadcast.recording ? ", recording" : "")
            let color: NSColor? = broadcast.recording ? NSColor(Desk.live) :
                (broadcast.state == .offline ? nil : NSColor(broadcast.state.tint))
            if item.toolTip != tip || broadcastColor != color {
                // A segment is read aloud, and reported to commands, by its picture's description.
                let symbol = Self.symbol(broadcast.recording ? "record.circle.fill" : "antenna.radiowaves.left.and.right", label)
                let image = color.flatMap { symbol.withSymbolConfiguration(.init(paletteColors: [$0])) } ?? symbol
                item.image = image
                (group.view as? NSSegmentedControl)?.setImage(image, forSegment: 0)
                broadcastColor = color
                setToolTip(tip, on: group, at: 0)
            }
            if item.label != label { item.label = label }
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
        @objc private func toggleSidebar() {
            run("set_workspace_panel", ["panel": DeskNavigation.shared.serviceOnly ? "displays" : "service"])
        }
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
