import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var showWorkspace = ShowWorkspace.shared
    @AppStorage(WorkspacePreference.transparency.key, store: ScreensPreferences.current) private var transparency = WorkspacePreference.transparency.initial

    var body: some View {
        GeometryReader { window in
            let scale = OperatorAppearance.shared.number(.interfaceScale)
            workspace
                .frame(width: window.size.width / scale, height: window.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
    }

    private var workspace: some View {
        GeometryReader { size in
            let layout = WorkspaceLayout(size: size.size)
            let wide = layout == .wide
            let medium = layout == .medium
            let compact = layout == .compact
            let inset = Desk.panelInset
            VStack(spacing: 0) {
                if navigation.showsTopBar(in: layout) {
                    // While editing, the editor bar takes the live strip's place, as ProPresenter's editor does.
                    if navigation.showsEditorBar { editorBar(compact: compact) } else { liveBar(compact: compact, width: size.size.width) }
                }
                if wide {
                    let showingSlides = navigation.destination == .run && navigation.form == nil && navigation.composer == nil
                    // Like ProPresenter, the theme editor gives the service list's room to its canvas, and both
                    // editors give it the Display panel's room unless the operator brings the panel back.
                    let editingThemes = !navigation.showsService(in: layout)
                    let showsDisplays = navigation.showsDisplays(in: layout)
                    let serviceWidth = showingSlides
                        ? min(218, max(180, size.size.width * 0.15))
                        : min(243, max(184, size.size.width * 0.169))
                    let displayWidth = showingSlides || editingThemes
                        ? min(288, max(212, size.size.width * 0.19))
                        : min(342, max(218, size.size.width * 0.22))
                    HStack(spacing: 0) {
                        if !editingThemes {
                            service.frame(width: serviceWidth * OperatorAppearance.shared.number(.serviceWidth))
                                .deskPanel().padding([.leading, .bottom], inset)
                        }
                        center(compact: false).padding(.leading, editingThemes ? inset : 0).padding(.trailing, showsDisplays ? 0 : inset)
                        if showsDisplays {
                            displays.frame(width: displayWidth * OperatorAppearance.shared.number(.outputWidth))
                                .deskPanel().padding([.trailing, .bottom], inset)
                        }
                    }
                } else if medium {
                    HStack(spacing: 0) {
                        if navigation.showsService(in: layout) {
                            service.frame(width: 225 * OperatorAppearance.shared.number(.serviceWidth))
                                .deskPanel().padding([.leading, .bottom], inset)
                        }
                        center(compact: false)
                        if navigation.showsDisplays(in: layout) {
                            displays.frame(width: min(240, size.size.width * 0.27) * OperatorAppearance.shared.number(.outputWidth))
                                .deskPanel().padding([.trailing, .bottom], inset)
                        }
                    }
                } else {
                    switch navigation.page {
                    case .slides: center(compact: true)
                    case .service: service
                    case .displays: displays
                    }
                    pageTabs
                }
            }
            .environment(\.deskLayout, layout)
            .background { OperatorWindowAnchor(layout: layout).accessibilityHidden(true) }
            #if os(macOS)
            .background {
                MacWorkspaceToolbar(store: store, showsSidebarToggle: medium, showsClock: wide)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            #endif
        }
        .background { DeskBackdrop().ignoresSafeArea() }
        .foregroundStyle(Desk.primary).tint(Desk.accent).preferredColorScheme(.dark)
        .transitionEditor(store: store)
        .modifier(OperatorRemovalDialog(store: store))
        .environment(\.slideObjectMedia, store.service.media)
        .environment(\.deskClose, { open(.run) })
        .onReceive(NotificationCenter.default.publisher(for: .screensConnectionsRequested)) { _ in open(.connections) }

    }

    /// The phone's page switcher floats above the page it controls.
    private var pageTabs: some View {
        HStack(spacing: 2) {
            ForEach(DeskPage.allCases, id: \.self) { target in
                let active = navigation.page == target
                Button { run("set_workspace_panel", ["panel": target.rawValue]) } label: {
                    Label(target.title, systemImage: target.symbol).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(active ? Desk.accent : Desk.secondary)
                        .background { Capsule().fill(.white.opacity(active ? 0.10 : 0)).operatorFeedback(for: active) }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).font(Desk.font(size: 12, weight: .semibold))
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4).deskGlass(in: Capsule())
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 4)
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

    private func center(compact: Bool) -> some View {
        GeometryReader { area in
            let media = navigation.showsMediaInCenter
            let side = media && area.size.width >= 660
            let inset = compact ? 0 : Desk.panelInset
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    pageContent(compact: compact)
                        .frame(maxWidth: .infinity,maxHeight: .infinity)
                    if side {
                        MediaBrowser(store: store, horizontal: false, close: toggleMedia)
                            .frame(width: min(224, area.size.width * 0.28))
                            .deskPanel().padding(.bottom, inset)
                    }
                }
                if media && !side {
                    MediaBrowser(store: store, horizontal: true, close: toggleMedia).frame(height: 132)
                        .deskPanel().padding([.horizontal, .bottom], compact ? 8 : inset)
                }
                if showWorkspace.drawerOpen, [.run, .show].contains(navigation.destination), navigation.form == nil, navigation.composer == nil {
                    ControlsDrawer(store: store, run: run).frame(height: min(320, max(200, area.size.height * 0.36)))
                        .deskPanel().padding([.horizontal, .bottom], compact ? 8 : inset)
                }
            }
        }
    }

    @ViewBuilder private func pageContent(compact: Bool) -> some View {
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
                SlideDesk(store: store, phoneLayout: compact, showTransparency: Binding(get: { transparency }, set: { run("set_workspace_preference", ["name":WorkspacePreference.transparency.rawValue,"enabled":$0]) }), run: run, show: show)
            case .edit: SlideEditorWorkspace(store: store, done: { open(.run) }, part: .content)
            case .connections: ServiceConnectionsView(store: store, onFinish: { open(.run) })
            case .broadcast: BroadcastDesk(store: store)
            case .bible: ScriptureLibraryView(store: store)
            case .transitions: TransitionDesk(store: store, done: { open(.run) })
            case .lyrics: LyricsImportView(store: store)
            case .appearance: AppearanceDesk(store: store, done: { open(.run) })
            case .assistant: AssistantSettingsView(store: store)
            case .displays: DisplaySetupDesk(store: store, run: run, show: show, done: { open(.run) })
            case .looks: DisplayLooksDesk(store: store, run: run, done: { open(.run) })
            case .themes: ThemeEditorWorkspace(store: store, done: { open(.run) }, part: .content)
            case .show: ShowModeDesk(store: store, run: run, show: show)
            case .control: ControlDesk(store: store, run: run, done: { open(.run) })
            case .band: BandDesk(store: store, run: run, done: { open(.run) })
            case .library: LibraryDesk(store: store, run: run, done: { open(.run) })
            case .song: SongDesk(store: store, run: run, done: { open(.run) })
            }
        }
    }

    /// Two bars share the row: where playback goes, and what is on the targeted display.
    /// Each is only as wide as its controls.
    private func liveBar(compact: Bool, width: CGFloat) -> some View {
        // Leave room for the scrollable layers and Clear All even when a display has a long name.
        let nameWidth = compact ? min(width / 3.6, 132) : min(width * 0.18, 240)
        return DeskGlassGroup(spacing: 10) {
            if compact {
                VStack(spacing: 8) {
                    HStack(spacing: 0) { playbackBar(nameWidth: nameWidth); Spacer(minLength: 0) }
                    displayBar(nameWidth: nameWidth, fills: true)
                }
            } else {
                HStack(spacing: 10) {
                    playbackBar(nameWidth: nameWidth)
                    displayBar(nameWidth: nameWidth, fills: false)
                    controlsButton
                    Spacer(minLength: 0)
                    ComingUpStrip(store: store, run: run)
                }
            }
        }
        .padding(.horizontal, compact ? 10 : Desk.panelInset).padding(.top, compact ? 6 : 2).padding(.bottom, compact ? 6 : 10)
    }

    @ViewBuilder private func editorBar(compact: Bool) -> some View {
        Group {
            if navigation.destination == .themes {
                ThemeEditorWorkspace(store: store, done: { open(.run) }, part: .bar)
            } else {
                SlideEditorWorkspace(store: store, done: { open(.run) }, part: .bar)
            }
        }
        .padding(.horizontal, compact ? 10 : Desk.panelInset).padding(.top, compact ? 6 : 2).padding(.bottom, compact ? 6 : 10)
    }

    /// Opens the controls drawer: macros, timers, messages, overlays and music.
    private var controlsButton: some View {
        Button { run("toggle_controls_drawer", [:]) } label: {
            Label("Controls", systemImage: "slider.horizontal.3").font(Desk.font(size: 12, weight: .semibold))
                .foregroundStyle(showWorkspace.drawerOpen ? Desk.accent : Desk.primary)
                .padding(.horizontal, 13).frame(height: Desk.barHeight)
        }
        .buttonStyle(.plain).deskGlass(in: Capsule(), interactive: true)
        .accessibilityIdentifier("controls-drawer-button")
        .help("Macros, timers, messages, overlays and music")
    }

    private var barRule: some View {
        Rectangle().fill(Desk.edge).frame(width: 1, height: 16).accessibilityHidden(true)
    }

    private func playbackBar(nameWidth: CGFloat) -> some View {
        HStack(spacing: 6) {
            PlaybackScopePicker(store: store, nameWidth: nameWidth, run: run)
            barRule.padding(.leading, 4)
            transport
        }
        .padding(.leading, 13).padding(.trailing, 3).frame(height: Desk.barHeight)
        .deskGlass(in: Capsule())
    }

    /// The target display, its layers and Clear All read as one group. Clear All follows the last layer.
    private func displayBar(nameWidth: CGFloat, fills: Bool) -> some View {
        HStack(spacing: 6) {
            outputPicker(nameWidth: nameWidth)
            barRule.padding(.horizontal, 4)
            LiveClearStrip(store: store, run: run, fills: fills)
            barRule.padding(.horizontal, 2)
            clearDisplay
        }
        .padding(.leading, 13).padding(.trailing, 3).frame(height: Desk.barHeight)
        .deskGlass(in: Capsule())
    }
    private var clearDisplay: some View {
        let output = store.selectedOutput
        let refreshDates = [Date()] + (output?.mediaClearEnd.map { [$0] } ?? [])
        return TimelineView(.explicit(refreshDates.sorted())) { tick in
            clearAllButton(output: output, active: output?.canClearAll(at: tick.date) == true)
        }
    }

    private func clearAllButton(output: StudioOutput?, active: Bool) -> some View {
        ClearAllButton(active: active) {
            if let output { run("clear_output", ["output_id": output.id]) }
        }
        .accessibilityIdentifier("clear-selected-output")
        .accessibilityLabel("Clear all on " + (output?.name ?? "display"))
        .help("Clear every layer on " + (output?.name ?? "the selected display"))
    }
    private func outputPicker(nameWidth: CGFloat) -> some View {
        Menu {
            ForEach(store.outputs) { output in
                Button { run("select_output", ["output_id":output.id]) } label: {
                    if output.id == store.selectedOutput?.id { Label(output.name, systemImage: "checkmark") } else { Text(output.name) }
                }
            }
        } label: {
            Label(store.selectedOutput?.name ?? "Display", systemImage: "display").font(Desk.font(size: 12, weight: .semibold))
                .foregroundStyle(Desk.accent).lineLimit(1)
                .frame(maxWidth: nameWidth, alignment: .leading)
        }.menuStyle(.borderlessButton).fixedSize().deskIcon("Display for layer controls and direct sends")
            .accessibilityValue(store.selectedOutput?.name ?? "No Display Selected")
    }
    private var transport: some View {
        HStack(spacing: 4) {
            Button { run("step_workspace_playback", ["action": "previous_slide"]) } label: {
                Image(systemName:"backward.end.fill").font(Desk.font(size: 11, weight: .semibold))
            }
                .buttonStyle(DeskIconButton(size: 28, tint: Desk.primary))
                .deskIcon("Previous slide").keyboardShortcut(.leftArrow,modifiers:.option)
            PrimaryPlaybackButton(run: run)
        }.disabled(store.selectedOutput == nil)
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
enum DeskPage: String, CaseIterable {
    case service, slides, displays
    var title: String { switch self { case .service:return "Service"; case .slides:return "Slides"; case .displays:return "Display" } }
    var symbol: String { switch self { case .service:return "list.bullet"; case .slides:return "rectangle.grid.2x2"; case .displays:return "display" } }
}
