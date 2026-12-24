#if os(iOS)
import SwiftUI

/// The iPad's toolbar, the counterpart of MacWorkspaceToolbar: the SCREENS title and logo, then the buttons Customize
/// Toolbar has placed, in its order. Run, Edit, Bible, Media, Themes and Controls; Prev, Next and Fwd; Clear All and the
/// layers; Live; Ask AI. Every button runs the same command as the Mac's, and a narrow window moves buttons into the »
/// menu in the Mac's order, Ask AI first.
struct IOSWorkspaceToolbar: ViewModifier {
    @ObservedObject var store: StudioStore
    /// The width the toolbar has, for deciding what moves into the » menu.
    let width: CGFloat
    /// The logo and SCREENS sit at the top of the sidebar, as on the Mac, and move here when the sidebar is closed.
    var showsBrand = false
    @ObservedObject private var layout = ToolbarLayout.shared
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var chat = ChatAppSettings.shared
    @ObservedObject private var showWorkspace = ShowWorkspace.shared

    /// What each button takes in the bar, for working out what fits. The pills give every button the width of its
    /// longest caption, as the Mac's do.
    private static let brandWidth: CGFloat = 150
    private static func width(of name: String) -> CGFloat {
        switch name {
        case "modes": CGFloat(IOSToolbarMode.allCases.count) * IOSToolbarWidth.modeWidth + 8
        case "playback": 3 * IOSToolbarWidth.playbackWidth + 8
        case "layers": CGFloat(LiveChannel.allCases.count + 1) * IOSToolbarWidth.layerWidth + 8
        case "live", "ask_ai": IOSToolbarWidth.singleWidth + 8
        case "space": 16
        default: 0
        }
    }

    /// The buttons that don't fit move into the » menu, Ask AI first, then Live, playback and the layers.
    private var overflow: [String] {
        // iPadOS puts about 14 points between toolbar items and keeps a margin at each end. Screens moves buttons
        // itself before iPadOS would fold them into its own More, so the » menu stays the Mac's.
        let room = width - (showsBrand ? Self.brandWidth : 0) - IOSToolbarWidth.singleWidth - 60
        var shown = layout.items
        var moved: [String] = []
        func total() -> CGFloat { shown.reduce(0) { $0 + Self.width(of: $1) + 14 } }
        for name in ToolbarLayout.overflowOrder where total() > room && shown.contains(name) {
            shown.removeAll { $0 == name }
            moved.append(name)
        }
        return moved
    }

    func body(content: Content) -> some View {
        let moved = overflow
        let shown = layout.items.filter { !moved.contains($0) }
        return content
            .toolbar {
                // Each group draws its own glass, with its names under it, as the Mac's toolbar does, so iPadOS's
                // shared glass behind the items is turned off.
                if showsBrand {
                    ToolbarItem(placement: .topBarLeading) { IOSToolbarBrand() }.iosToolbarOwnGlass()
                }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, name in
                    ToolbarItem(placement: .topBarLeading) { item(name) }.iosToolbarOwnGlass()
                }
                ToolbarItem(placement: .topBarTrailing) { more(moved) }.iosToolbarOwnGlass()
            }
            .toolbarTitleDisplayMode(.inline)
            .onAppear { layout.hasToolbar = true; layout.overflow = moved }
            .onDisappear { layout.hasToolbar = false }
            .onChange(of: moved) { _, next in layout.overflow = next }
            .sheet(isPresented: Binding(get: { layout.customizing }, set: { if !$0 { run("show_toolbar_customization", ["visible": false]) } })) {
                IOSToolbarCustomizer(run: run)
            }
    }

    @ViewBuilder private func item(_ name: String) -> some View {
        switch name {
        case "modes": IOSToolbarModes(store: store, run: run)
        case "playback": IOSToolbarPlayback(store: store, run: run)
        case "layers": IOSToolbarLayers(store: store, run: run)
        case "live": liveButton
        case "ask_ai": askAIButton
        case "space": Color.clear.frame(width: 16, height: 1).accessibilityHidden(true)
        default: Spacer(minLength: 0).accessibilityHidden(true)
        }
    }

    /// The Live button keeps its short name whatever the stream is doing. The stream's state shows in the picture's
    /// color, a recording in a red record picture, and both in its label, as on the Mac.
    private var liveButton: some View {
        let state = other.broadcastState, recording = other.recording
        let tint: Color = recording ? Desk.live : (state == .offline ? Desk.primary : state.tint)
        return IOSToolbarPill(captions: [("Live", IOSToolbarWidth.singleWidth)]) {
            Button { run("open_workspace_view", ["view": DeskDestination.broadcast.rawValue]) } label: {
                IOSToolbarIcon(symbol: recording ? "record.circle.fill" : "antenna.radiowaves.left.and.right", tint: tint, width: IOSToolbarWidth.singleWidth)
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live")
        .accessibilityIdentifier(ToolbarLayoutIDs.live)
        .accessibilityValue(state.rawValue + (recording ? ", recording" : ""))
    }

    private var askAIButton: some View {
        IOSToolbarPill(captions: [(ChatAppSettings.toolbarTitle, IOSToolbarWidth.singleWidth)]) {
            Button { chat.launchFromToolbar(store: store) } label: {
                IOSToolbarIcon(symbol: "sparkles", tint: Desk.primary, width: IOSToolbarWidth.singleWidth)
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ChatAppSettings.toolbarTitle)
        .accessibilityIdentifier(ToolbarLayoutIDs.askAI)
        .accessibilityHint(chat.toolbarHelp)
    }

    /// iPhone and iPad keep a More menu, as AGENTS.md says, with the buttons that did not fit, moved out of the toolbar.
    private func more(_ moved: [String]) -> some View {
        Menu {
            if !moved.isEmpty {
                ForEach(moved, id: \.self) { name in overflowItems(name) }
                Divider()
            }
            // The Mac's menu bar, menu for menu, from the same views, then Settings.
            Menu("File") { FileMenuItems(store: store) }
            Menu("Edit") {
                UndoRedoMenuItems(store: store)
                Divider()
                IOSTextEditMenuItems()
                EditorEditMenuItems(store: store)
            }
            Menu("View") {
                ViewMenuTopItems(store: store)
                ViewMenuBottomItems(store: store)
            }
            Menu("Presentation") { PresentationMenuItems(store: store) }
            Menu("Displays") { DisplaysMenuItems(store: store) }
            Menu("Window") { WindowMenuItems(store: store) }
            Menu("Help") { HelpMenuItems(store: store) }
            Divider()
            Button("Settings…") { run("open_settings", [:]) }
        } label: {
            IOSToolbarPill(captions: [("More", IOSToolbarWidth.singleWidth)]) {
                IOSToolbarIcon(symbol: "ellipsis", tint: Desk.primary, width: IOSToolbarWidth.singleWidth)
            }
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("workspace-options")
    }

    @ViewBuilder private func overflowItems(_ name: String) -> some View {
        switch name {
        case "playback":
            ForEach(IOSToolbarPlayback.actions, id: \.self) { action in
                Button { run("step_workspace_playback", ["action": action.rawValue]) } label: { MenuPictureLabel(action.menuTitle, systemImage: IOSToolbarPlayback.symbol(action)) }
            }
        case "layers":
            Menu {
                if let output = store.selectedOutput {
                    Button(role: .destructive) { run("clear_output", ["output_id": output.id]) } label: { MenuPictureLabel("Clear All", systemImage: "xmark.circle.fill") }
                        .disabled(!output.canClearAll(at: .now))
                    ForEach(LiveChannel.allCases, id: \.self) { channel in
                        Button { run("clear_output_channel", ["output_id": output.id, "channel": channel.rawValue]) } label: { MenuPictureLabel("Clear \(channel.title)", systemImage: channel.symbol) }
                            .disabled(!output.isActive(channel))
                    }
                }
            } label: { MenuPictureLabel("Clear Layers", systemImage: "xmark.circle") }
        case "live": Button { run("open_workspace_view", ["view": DeskDestination.broadcast.rawValue]) } label: { MenuPictureLabel("Live", systemImage: "antenna.radiowaves.left.and.right") }
        case "ask_ai": Button { chat.launchFromToolbar(store: store) } label: { MenuPictureLabel(ChatAppSettings.toolbarTitle, systemImage: "sparkles") }
        case "modes":
            Menu {
                ForEach(IOSToolbarMode.allCases, id: \.self) { mode in
                    Button { mode.activate(run) } label: { MenuPictureLabel(mode.rawValue, systemImage: mode.symbol) }
                }
            } label: { MenuPictureLabel("Workspace", systemImage: "square.grid.2x2") }
        default: EmptyView()
        }
    }

    private func run(_ command: String, _ arguments: JSONRecord) {
        store.dispatch(command, arguments) { ServiceFiles.shared.issue = $0.localizedDescription }
    }
}

/// Cut, Copy, Paste, Delete and Select All, which macOS puts at the top of every Edit menu. They act on whatever
/// has the keyboard, as on the Mac.
private struct IOSTextEditMenuItems: View {
    var body: some View {
        Button("Cut") { send(#selector(UIResponderStandardEditActions.cut(_:))) }
        Button("Copy") { send(#selector(UIResponderStandardEditActions.copy(_:))) }
        Button("Paste") { send(#selector(UIResponderStandardEditActions.paste(_:))) }
        Button("Delete") { send(#selector(UIResponderStandardEditActions.delete(_:))) }
        Button("Select All") { send(#selector(UIResponderStandardEditActions.selectAll(_:))) }
    }

    private func send(_ action: Selector) { UIApplication.shared.sendAction(action, to: nil, from: nil, for: nil) }
}

/// The accessibility names of the toolbar's buttons, the same as the Mac toolbar's identifiers.
enum ToolbarLayoutIDs {
    static let modes = "workspace-modes"
    static let playback = "workspace-transport"
    static let layers = "workspace-layers"
    static let live = "workspace-broadcast"
    static let askAI = "workspace-chat"
}

/// SCREENS beside the logo, as on the Mac's title bar.
struct IOSToolbarBrand: View {
    private var appearance: OperatorAppearance { OperatorAppearance.shared }

    var body: some View {
        let size = appearance.number(.toolbarBrandSize)
        HStack(spacing: 6) {
            ScreenMark(width: (size * 1.35).rounded())
            Text("SCREENS").font(appearance.titleFont.font(size: size)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("workspace-title")
    }
}

extension OperatorAppearance.TitleFont {
    /// The title's typeface in SwiftUI, as the Mac's toolbar draws it.
    func font(size: CGFloat) -> Font {
        switch self {
        case .avenirNext: .custom("AvenirNext-DemiBold", size: size)
        case .system: .system(size: size, weight: .semibold)
        case .rounded: .system(size: size, weight: .semibold, design: .rounded)
        }
    }
}

/// The width of each button in the toolbar's groups, near the Mac's.
enum IOSToolbarWidth {
    static let modeWidth: CGFloat = 46
    static let playbackWidth: CGFloat = 40
    static let layerWidth: CGFloat = 52
    static let singleWidth: CGFloat = 34
}

/// One group of the toolbar as the Mac draws it: the buttons' symbols in a glass capsule, and each button's name
/// under it. iPadOS's toolbar has no names under its buttons, so Screens draws the Mac's look itself.
struct IOSToolbarPill<Buttons: View>: View {
    /// Each button's name and width, in order.
    let captions: [(String, CGFloat)]
    var dimmed: Set<Int> = []
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 0) { buttons() }
                .padding(3)
                .deskGlass(in: Capsule(), interactive: true)
            HStack(spacing: 0) {
                ForEach(Array(captions.enumerated()), id: \.offset) { index, caption in
                    Text(caption.0).font(Desk.font(size: 10, weight: .medium))
                        .foregroundStyle(dimmed.contains(index) ? Desk.quiet : Desk.secondary)
                        .lineLimit(1).fixedSize()
                        .frame(width: caption.1)
                }
            }
            .padding(.horizontal, 3)
            .accessibilityHidden(true)
        }
    }
}

/// A button's symbol inside a toolbar group. The chosen place is filled with the accent color, as the Mac shows Run.
struct IOSToolbarIcon: View {
    let symbol: String
    var tint: Color = Desk.primary
    var active = false
    let width: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(active ? Desk.onAccent : tint)
            .frame(width: width, height: 28)
            .background { Capsule().fill(Desk.accent).opacity(active ? 1 : 0) }
            .contentShape(Rectangle())
    }
}

extension ToolbarItem {
    /// Leaves the item's own glass in place of the glass iPadOS shares between toolbar items.
    @ToolbarContentBuilder func iosToolbarOwnGlass() -> some ToolbarContent {
        if #available(iOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// Run, Edit, Bible, Media, Themes and Controls, as the Mac toolbar's first group.
enum IOSToolbarMode: String, CaseIterable {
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

    @MainActor var isActive: Bool {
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

    @MainActor func activate(_ run: (String, JSONRecord) -> Void) {
        switch self {
        case .run: run("open_workspace_view", ["view": DeskDestination.run.rawValue])
        case .edit: run("open_workspace_view", ["view": DeskDestination.edit.rawValue])
        case .bible: run("open_workspace_view", ["view": DeskDestination.bible.rawValue])
        case .media: run("show_media_browser", ["visible": !DeskNavigation.shared.mediaOpen])
        case .themes: run("show_theme_browser", ["visible": !DeskNavigation.shared.themeBrowserOpen])
        case .controls: run("toggle_controls_drawer", [:])
        }
    }
}

private struct IOSToolbarModes: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var showWorkspace = ShowWorkspace.shared

    var body: some View {
        IOSToolbarPill(captions: IOSToolbarMode.allCases.map { ($0.rawValue, IOSToolbarWidth.modeWidth) }) {
            ForEach(IOSToolbarMode.allCases, id: \.self) { mode in
                let active = mode.isActive
                Button { mode.activate(run) } label: {
                    IOSToolbarIcon(symbol: mode.symbol, active: active, width: IOSToolbarWidth.modeWidth)
                }
                .accessibilityLabel(mode.rawValue)
                .buttonStyle(.plain)
                .accessibilityIdentifier(mode.identifier)
                .accessibilityAddTraits(active ? .isSelected : [])
                .popover(isPresented: mode == .themes ? themeBrowser : .constant(false), arrowEdge: .bottom) {
                    ThemeBrowser(store: store)
                        .frame(width: ThemeBrowser.size.width, height: ThemeBrowser.size.height)
                        .preferredColorScheme(.dark)
                }
            }
        }
        .accessibilityIdentifier(ToolbarLayoutIDs.modes)
    }

    /// The Themes pop-up follows the shared navigation state, so its button and a command open the same thing.
    private var themeBrowser: Binding<Bool> {
        Binding(get: { navigation.themeBrowserOpen }, set: { open in
            if !open, navigation.themeBrowserOpen { run("show_theme_browser", ["visible": false]) }
        })
    }
}

/// Prev, Next and Fwd: the first slide of the previous service item, the next slide, and the first slide of the next
/// service item (Jerry, December 2026). Next is marked blue.
private struct IOSToolbarPlayback: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    static let actions: [PlaybackAction] = [.previousItem, .nextSlide, .nextItem]
    private static let captions = ["Prev", "Next", "Fwd"]
    private static let identifiers = ["previous-item", "primary-playback", "next-item"]

    static func symbol(_ action: PlaybackAction) -> String {
        switch action {
        case .previousItem: "backward.fill"
        case .nextItem: "forward.fill"
        default: "play.fill"
        }
    }

    var body: some View {
        IOSToolbarPill(captions: Self.captions.map { ($0, IOSToolbarWidth.playbackWidth) },
                       dimmed: store.selectedOutput == nil ? [0, 1, 2] : []) {
            ForEach(Array(Self.actions.enumerated()), id: \.offset) { index, action in
                Button { run("step_workspace_playback", ["action": action.rawValue]) } label: {
                    IOSToolbarIcon(symbol: Self.symbol(action), tint: action == .nextSlide ? Desk.accent : Desk.primary,
                                   width: IOSToolbarWidth.playbackWidth)
                }
                .buttonStyle(.plain)
                .disabled(store.selectedOutput == nil)
                .accessibilityLabel(action.menuTitle)
                .accessibilityIdentifier(Self.identifiers[index])
            }
        }
        .accessibilityIdentifier(ToolbarLayoutIDs.playback)
    }
}

/// Clear All and the layers in one pill, each named underneath. A live layer is red and clears in one tap; an empty one
/// is gray and disabled, as on the Mac. They act on the selected display.
private struct IOSToolbarLayers: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void

    var body: some View {
        // A layer can stop being live with no edit, such as media finishing, so the layers look again each second.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let output = store.selectedOutput
            let name = output?.name ?? "the selected display"
            let all = output?.canClearAll(at: context.date) == true
            let quiet = Set([all ? -1 : 0] + LiveChannel.allCases.enumerated().compactMap { output?.isActive($1) == true ? nil : $0 + 1 })
            let width = IOSToolbarWidth.layerWidth
            IOSToolbarPill(captions: [("Clear All", width)] + LiveChannel.allCases.map { ($0 == .announcement ? "Announce" : $0.title, width) },
                           dimmed: quiet) {
                Button { if let output { run("clear_output", ["output_id": output.id]) } } label: {
                    IOSToolbarIcon(symbol: "xmark.circle.fill", tint: all ? Desk.live : Desk.quiet, width: width)
                }
                .buttonStyle(.plain).disabled(!all)
                .accessibilityLabel("Clear every layer on " + name)
                .accessibilityIdentifier("clear-selected-output")
                ForEach(LiveChannel.allCases, id: \.self) { channel in
                    let active = output?.isActive(channel) == true
                    Button { if let output { run("clear_output_channel", ["output_id": output.id, "channel": channel.rawValue]) } } label: {
                        IOSToolbarIcon(symbol: channel.symbol, tint: active ? Desk.live : Desk.quiet, width: width)
                    }
                    .buttonStyle(.plain).disabled(!active)
                    .accessibilityLabel("Clear \(channel.title) on " + name)
                    .accessibilityIdentifier("channel-" + channel.rawValue)
                }
            }
        }
        .accessibilityIdentifier(ToolbarLayoutIDs.layers)
    }
}

/// Customize Toolbar on iPad: the buttons in the toolbar, in order, to drag into a new order or remove, and the ones
/// that can be added. Every change runs set_toolbar_layout or add_toolbar_button, as the Mac's palette does.
private struct IOSToolbarCustomizer: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var layout = ToolbarLayout.shared

    var body: some View {
        NavigationStack {
            List {
                Section("In the toolbar") {
                    ForEach(Array(layout.items.enumerated()), id: \.offset) { _, name in
                        Label(ToolbarLayout.title(name), systemImage: symbol(name))
                    }
                    .onMove { from, to in
                        var next = layout.items
                        next.move(fromOffsets: from, toOffset: to)
                        run("set_toolbar_layout", ["items": next])
                    }
                    .onDelete { offsets in
                        var next = layout.items
                        next.remove(atOffsets: offsets)
                        run("set_toolbar_layout", ["items": next])
                    }
                }
                Section("Add") {
                    ForEach(ToolbarLayout.entries.filter { ToolbarLayout.isSpace($0.name) || !layout.items.contains($0.name) }, id: \.name) { entry in
                        Button {
                            if ToolbarLayout.isSpace(entry.name) { run("set_toolbar_layout", ["items": layout.items + [entry.name]]) }
                            else { run("add_toolbar_button", ["item": entry.name]) }
                        } label: { Label(entry.title, systemImage: entry.symbol) }
                    }
                }
                Section {
                    Button("Restore Default") { run("reset_toolbar_layout", [:]) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Toolbar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { run("show_toolbar_customization", ["visible": false]) } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func symbol(_ name: String) -> String { ToolbarLayout.entries.first { $0.name == name }?.symbol ?? "questionmark" }
}
#endif
