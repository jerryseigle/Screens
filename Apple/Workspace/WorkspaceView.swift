import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var displayPanel = DisplayPanelWindow.shared
    @ObservedObject private var showWorkspace = ShowWorkspace.shared
    @ObservedObject private var askAI = AskAI.shared
    @ObservedObject private var askPlace = AskAIPlace.shared
    @AppStorage(WorkspacePreference.transparency.key, store: ScreensPreferences.current) private var transparency = WorkspacePreference.transparency.initial

    var body: some View {
        #if os(iOS)
        // iPhone has a layout of its own (Jerry, December 2026). Mac and iPad, at any window size, share the one below.
        if PhoneLayout.isPhone {
            styled(PhoneWorkspace(store: store, run: run) { pageContent }
                .background { OperatorWindowAnchor().accessibilityHidden(true) })
        } else { scaled }
        #else
        scaled
        #endif
    }

    private var scaled: some View {
        GeometryReader { window in
            let scale = OperatorAppearance.shared.number(.interfaceScale)
            styled(workspace)
                .frame(width: window.size.width / scale, height: window.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
    }

    private var workspace: some View {
        GeometryReader { size in
            nativeSidebarWorkspace(size: size.size)
                .background { OperatorWindowAnchor().accessibilityHidden(true) }
                #if os(macOS)
                .background {
                    // Trial on native-sidebar: the clock sits at the foot of the service sidebar, so the toolbar has room.
                    MacWorkspaceToolbar(store: store, showsClock: false)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
                #endif
        }
    }

    /// The backdrop, colors, dialogs and closing every layout of the window shares.
    private func styled(_ content: some View) -> some View {
        content
        .background { DeskBackdrop().ignoresSafeArea() }
        .foregroundStyle(Desk.primary).tint(Desk.accent).preferredColorScheme(.dark)
        .transitionEditor(store: store)
        .modifier(OperatorRemovalDialog(store: store))
        .environment(\.slideObjectMedia, store.service.media)
        .environment(\.deskClose, { open(.run) })
        .onReceive(NotificationCenter.default.publisher(for: .screensConnectionsRequested)) { _ in open(.connections) }
    }

    /// While editing, the editor bar takes the live strip's place, as ProPresenter's editor does.
    @ViewBuilder private var topBar: some View {
        if navigation.showsEditorBar { editorBar } else {
            // Trial on native-sidebar: the transport and layers sit in the toolbar, so there is no second row.
            Color.clear.frame(height: 6)
        }
    }

    /// Trial on the native-sidebar branch: the service list lives in the system's own sidebar, which runs the
    /// full height of the window in Liquid Glass, and the slides and Display panel sit beside it. This is the one
    /// layout on Mac and iPad, at every window size (Jerry, December 2026).
    private func nativeSidebarWorkspace(size: CGSize) -> some View {
        let inset = Desk.panelInset
        let showingSlides = navigation.destination == .run && navigation.form == nil && navigation.composer == nil
        let serviceHidden = !navigation.showsService
        let showsDisplays = navigation.showsDisplays
        let serviceWidth = (showingSlides ? min(218, max(180, size.width * 0.15)) : min(243, max(184, size.width * 0.169)))
            * OperatorAppearance.shared.number(.serviceWidth)
        let displayWidth = showingSlides || serviceHidden
            ? min(288, max(212, size.width * 0.19))
            : min(342, max(218, size.width * 0.22))
        // The sidebar closes for the theme editor and when the operator closes it. Dragging the sidebar shut runs
        // show_service_sidebar, as View › Hide Sidebar does, so View › Show Sidebar can always bring it back.
        let columns = Binding<NavigationSplitViewVisibility>(
            get: { serviceHidden ? .detailOnly : .all },
            set: { choice in
                let editingThemes = navigation.destination == .themes && navigation.form == nil
                let visible = choice != .detailOnly
                guard !editingThemes, visible == navigation.sidebarHidden else { return }
                run("show_service_sidebar", ["visible": visible])
            })
        return NavigationSplitView(columnVisibility: columns) {
            service
                .frame(minWidth: 220, idealWidth: max(250, serviceWidth + 40), maxWidth: 340)
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 220, ideal: max(250, serviceWidth + 40), max: 340)
                #else
                .modifier(IOSSidebarColumnWidth(ideal: max(250, serviceWidth + 40)))
                #endif
                .toolbar(removing: .sidebarToggle)
                #if os(iOS)
                // The logo and SCREENS at the top of the sidebar, where the Mac's title bar puts them.
                .toolbar { ToolbarItem(placement: .topBarLeading) { IOSToolbarBrand() }.iosToolbarOwnGlass() }
                #endif
        } detail: {
            VStack(spacing: 0) {
                topBar
                HStack(spacing: 0) {
                    let asks = askAI.visible && !askPlace.detached
                    let asksLeft = asks && askPlace.side == .left || askPlace.over == .left, asksRight = asks && askPlace.side == .right || askPlace.over == .right
                    let beside = showsDisplays || displayPanel.overPlace || asksLeft || asksRight
                    center(besidePanel: beside).padding(.trailing, beside ? 0 : inset)
                    if asksLeft { askPanel(asks, width: size.width, inset: inset) }
                    if showsDisplays {
                        displays.frame(width: displayWidth * OperatorAppearance.shared.number(.outputWidth))
                            .deskPanel()
                            #if os(macOS)
                            // Its size in the window's own points, whatever the interface scale, for the detached window.
                            .onGeometryChange(for: CGSize.self) { $0.frame(in: .global).size } action: { displayPanel.placeSize = $0 }
                            #endif
                            .padding([.trailing, .bottom], inset)
                    } else if displayPanel.overPlace {
                        DisplayPanelPlace().frame(width: displayWidth * OperatorAppearance.shared.number(.outputWidth))
                            .padding([.trailing, .bottom], inset)
                    }
                    if asksRight { askPanel(asks, width: size.width, inset: inset) }
                }
            }
            .background { DeskBackdrop().ignoresSafeArea() }
            #if os(iOS)
            // The toolbar sits over the slides beside the sidebar, as the Mac's does.
            .modifier(IOSWorkspaceToolbar(store: store, width: size.width - (serviceHidden ? 0 : max(250, serviceWidth + 40)), showsBrand: serviceHidden))
            #endif
        }
        .navigationSplitViewStyle(.balanced)
    }

    /// Ask AI, as tall as the Display panel and on the side of it the operator chose, or its place while its window is
    /// dragged over it.
    private func askPanel(_ open: Bool, width: CGFloat, inset: CGFloat) -> some View {
        Group {
            if open {
                AskAIPanel(store: store, run: run).deskPanel()
                    #if os(macOS)
                    .onGeometryChange(for: CGSize.self) { $0.frame(in: .global).size } action: { askPlace.placeSize = $0 }
                    #endif
            } else { DisplayPanelPlace() }
        }
        .frame(width: min(320, max(230, width * 0.21)))
        .padding([.trailing, .bottom], inset)
    }

    private var service: some View {
        ServicePanel(store: store, run: run, show: show, choose: { item in
            run("select_item", ["item_id":item.id])
            open(navigation.destination == .edit ? .edit : .run)
        })
    }
    private var displays: some View {
        DisplayPanel(store: store, run: run, show: show) { output, channel in
            run("open_live_controls", ["output_id": output.id, "channel": channel.rawValue])
        }
    }

    /// The page with the Media bin and Controls. With a panel to its right, the bin keeps the same gap from it as the
    /// other panels keep from each other.
    private func center(besidePanel: Bool) -> some View {
        GeometryReader { area in
            let media = navigation.showsMediaInCenter
            let side = media && area.size.width >= 660
            let inset = Desk.panelInset
            VStack(spacing: 0) {
                if ![.edit, .themes].contains(navigation.destination) { PremiumMessage(run: run).padding([.horizontal, .bottom], inset) }
                HStack(spacing: 0) {
                    pageContent
                        .frame(maxWidth: .infinity,maxHeight: .infinity)
                        .overlay(alignment: .bottom) { DirectorCardView(run: run) }
                    if side {
                        MediaBrowser(store: store, horizontal: false, close: toggleMedia)
                            .frame(width: min(224, area.size.width * 0.28))
                            .deskPanel().padding(.bottom, inset).padding(.trailing, besidePanel ? inset : 0)
                    }
                }
                if media && !side {
                    MediaBrowser(store: store, horizontal: true, close: toggleMedia).frame(height: 132)
                        .deskPanel().padding([.horizontal, .bottom], inset)
                }
                if showWorkspace.drawerOpen, [.run, .show].contains(navigation.destination), navigation.form == nil, navigation.composer == nil {
                    // Exactly as wide as its place, so nothing inside it can push it under the panel beside it.
                    ControlsDrawer(store: store, run: run)
                        .frame(width: max(0, area.size.width - inset * 2), height: min(320, max(200, area.size.height * 0.36)))
                        .clipped()
                        .deskPanel().padding([.horizontal, .bottom], inset)
                }
            }
        }
    }

    @ViewBuilder private var pageContent: some View {
        if let form = navigation.form {
            DeskEditorSheet(store: store, sheet: form).id(form.id)
        } else if let channel = navigation.composer {
            VStack(spacing: 0) {
                HStack { Spacer(); Button("Done") { open(.run) }.buttonStyle(DeskControl(floating: true)) }.padding(.horizontal, 16).padding(.top, 10)
                LiveComposer(store: store, channel: channel, run: run).id(channel.id)
            }
        } else {
            switch navigation.destination {
            case .run:
                SlideDesk(store: store, showTransparency: Binding(get: { transparency }, set: { run("set_workspace_preference", ["name":WorkspacePreference.transparency.rawValue,"enabled":$0]) }), run: run, show: show)
            case .edit: SlideEditorWorkspace(store: store, done: { open(.run) }, part: .content)
            case .connections: ServiceConnectionsView(store: store, onFinish: { open(.run) })
            case .broadcast: BroadcastDesk(store: store)
            case .bible: ScriptureLibraryView(store: store)
            case .transitions: TransitionDesk(store: store, done: { open(.run) })
            case .lyrics: LyricsImportView(store: store)
            case .appearance: AppearanceDesk(store: store, done: { open(.run) })
            case .assistant: AssistantSettingsView(store: store)
            case .displays: DisplaySetupDesk(store: store, run: run, done: { open(.run) })
            case .looks: DisplayLooksDesk(store: store, run: run, done: { open(.run) })
            case .themes: ThemeEditorWorkspace(store: store, done: { open(.run) }, part: .content)
            case .show: ShowModeDesk(store: store, run: run, show: show)
            case .control: ControlDesk(store: store, run: run, done: { open(.run) })
            case .band: DirectorDesk(store: store, run: run, done: { open(.run) })
            case .library: LibraryDesk(store: store, run: run, done: { open(.run) })
            case .song: SongDesk(store: store, run: run, done: { open(.run) })
            }
        }
    }

    /// Space between the toolbar and the bar beneath it. On Mac the toolbar's captions sit just above, so the bar
    /// stands clear of them.
    private static let barTopGap: CGFloat = 12

    private var editorBar: some View {
        Group {
            if navigation.destination == .themes {
                ThemeEditorWorkspace(store: store, done: { open(.run) }, part: .bar)
            } else {
                SlideEditorWorkspace(store: store, done: { open(.run) }, part: .bar)
            }
        }
        .padding(.horizontal, Desk.panelInset).padding(.top, Self.barTopGap).padding(.bottom, 10)
    }

    private func open(_ view: DeskDestination) { run("open_workspace_view",["view":view.rawValue]) }
    private func toggleMedia() {
        let show = !navigation.mediaOpen
        run("show_media_browser",["visible":show])
    }
    private func show(_ sheet: DeskSheet) {
        switch sheet {
        case .editSlide(let slide): run("select_slide",["slide_id":slide.id]); open(.edit)
        case .addSlide(let item): run("add_slide", ["item_id":item.id,"label":"New slide"]); open(.edit)
        default: run("open_workspace_form", sheet.commandFields)
        }
    }
    private func run(_ command: String, _ args: JSONRecord) {
        store.dispatch(command, args) { ServiceFiles.shared.issue = $0.localizedDescription }
    }
}

#if os(iOS)
/// The service sidebar's column on iPad: the width chosen with set_service_sidebar_width, or the one that follows the
/// appearance setting.
private struct IOSSidebarColumnWidth: ViewModifier {
    let ideal: Double
    @ObservedObject private var width = ServiceSidebarWidth.shared

    func body(content: Content) -> some View {
        Group {
            if let chosen = width.chosen {
                content.navigationSplitViewColumnWidth(chosen)
            } else {
                content.navigationSplitViewColumnWidth(min: 220, ideal: ideal, max: 340)
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width.drawn = $0.rounded() }
    }
}
#endif
