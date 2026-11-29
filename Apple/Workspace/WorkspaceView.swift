import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared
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
            let wide = size.size.width >= 970 && size.size.height > 440
            let medium = !wide && size.size.width >= 640 && size.size.height > 440
            let compact = !wide && !medium
            VStack(spacing: 0) {
                header(compact: compact, wide: wide, medium: medium)
                DeskRule()
                if !compact || navigation.page == .slides {
                    liveBar(compact: compact)
                    DeskRule()
                }
                if wide {
                    let showingSlides = navigation.destination == .run && navigation.form == nil && navigation.composer == nil
                    let serviceWidth = showingSlides
                        ? min(210, max(172, size.size.width * 0.145))
                        : min(243, max(177, size.size.width * 0.169))
                    let displayWidth = showingSlides
                        ? min(280, max(204, size.size.width * 0.185))
                        : min(342, max(211, size.size.width * 0.22))
                    HStack(spacing: 0) {
                        service.frame(width: serviceWidth * OperatorAppearance.shared.number(.serviceWidth))
                        DeskRule(vertical: true)
                        center(compact: false)
                        DeskRule(vertical: true)
                        displays.frame(width: displayWidth * OperatorAppearance.shared.number(.outputWidth))
                    }
                } else if medium {
                    HStack(spacing: 0) {
                        if navigation.serviceOnly { service.frame(width: 225 * OperatorAppearance.shared.number(.serviceWidth)); DeskRule(vertical: true) }
                        center(compact: false)
                        if !navigation.serviceOnly { DeskRule(vertical: true); displays.frame(width: min(240, size.size.width * 0.27) * OperatorAppearance.shared.number(.outputWidth)) }
                    }
                } else {
                    switch navigation.page {
                    case .slides: center(compact: true)
                    case .service: service
                    case .displays: displays
                    }
                    DeskRule()
                    HStack {
                        ForEach(DeskPage.allCases, id: \.self) { target in
                            Button { run("set_workspace_panel", ["panel": target.rawValue]) } label: {
                                Label(target.title, systemImage: target.symbol).frame(maxWidth: .infinity, minHeight: 42)
                                    .foregroundStyle(navigation.page == target ? Desk.accent : Desk.secondary)
                            }.buttonStyle(.plain).font(Desk.font(size: 12, weight: .semibold))
                        }
                    }.padding(.horizontal, 5).background(Desk.panel)
                }
            }
        }
        .background(Desk.canvas).foregroundStyle(Desk.primary).tint(Desk.accent).preferredColorScheme(.dark)
        .transitionEditor(store: store)
        .modifier(OperatorRemovalDialog(store: store))
        .environment(\.slideObjectMedia, store.service.media)
        .environment(\.deskClose, { open(.run) })
        .onReceive(NotificationCenter.default.publisher(for: .screensConnectionsRequested)) { _ in open(.connections) }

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
            let media = navigation.mediaOpen && [.run, .edit].contains(navigation.destination) && navigation.form == nil && navigation.composer == nil
            let side = media && area.size.width >= 660
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    pageContent(compact: compact)
                        .frame(maxWidth: .infinity,maxHeight: .infinity)
                    if side { DeskRule(vertical: true); MediaBrowser(store: store, horizontal: false, close: toggleMedia).frame(width: min(207, area.size.width * 0.265)) }
                }
                if media && !side {
                    DeskRule()
                    MediaBrowser(store: store, horizontal: true, close: toggleMedia).frame(height: 125)
                }
            }
        }
    }

    @ViewBuilder private func pageContent(compact: Bool) -> some View {
        if let form = navigation.form {
            DeskEditorSheet(store: store, sheet: form).id(form.id)
        } else if let channel = navigation.composer {
            VStack(spacing: 0) {
                HStack { Spacer(); Button("Done") { open(.run) }.buttonStyle(DeskControl()) }.padding(.horizontal, 12).padding(.top, 8)
                LiveComposer(store: store, channel: channel, run: run).id(channel.id)
            }
        } else {
            switch navigation.destination {
            case .run:
                SlideDesk(store: store, phoneLayout: compact, showTransparency: Binding(get: { transparency }, set: { run("set_workspace_preference", ["name":WorkspacePreference.transparency.rawValue,"enabled":$0]) }), run: run, show: show)
            case .edit: SlideEditorWorkspace(store: store, done: { open(.run) })
            case .connections: ServiceConnectionsView(store: store, onFinish: { open(.run) })
            case .broadcast: BroadcastDesk(store: store)
            case .bible: ScriptureLibraryView(store: store)
            case .transitions: TransitionDesk(store: store, done: { open(.run) })
            case .lyrics: LyricsImportView(store: store)
            case .appearance: AppearanceDesk(store: store, done: { open(.run) })
            case .assistant: ScrollView { AssistantSettingsView(store: store).frame(maxWidth: 640) }
            case .displays: DisplaySetupDesk(store: store, run: run, show: show, done: { open(.run) })
            case .looks: DisplayLooksDesk(store: store, run: run, done: { open(.run) })
            case .themes: PresentationThemeDesk(store: store, done: { open(.run) })
            }
        }
    }

    private func header(compact: Bool, wide: Bool, medium: Bool) -> some View {
        HStack(spacing: compact ? 5 : 12) {
            if wide {
                HStack(spacing: 8) { ScreenMark(); Text("Screens").font(Desk.font(size: 20, weight: .bold)).tracking(-0.85) }
                    .frame(minWidth: 139, alignment: .leading)
            } else if medium {
                Button { run("set_workspace_panel", ["panel": navigation.serviceOnly ? "displays" : "service"]) } label: { Image(systemName: "sidebar.left") }.deskIcon("Service sidebar")
            }
            HStack(spacing: 2) {
                tab("Run", "play.fill", active: navigation.destination == .run && navigation.form == nil && navigation.composer == nil) { open(.run) }
                tab("Edit", "pencil", active: navigation.destination == .edit && navigation.form == nil) { open(.edit) }
            }.padding(3).background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 7))
            tab("Bible", "book", active: navigation.destination == .bible) { open(.bible) }
            tab("Media", "photo.on.rectangle", active: navigation.mediaOpen) { toggleMedia() }
            Spacer(minLength: 0)
            if compact { CompactBroadcastControl { open(.broadcast) } }
            if !compact {
                Button { open(.broadcast) } label: { BroadcastBadge() }.buttonStyle(.plain).deskIcon("Broadcast studio")
                if wide {
                    TimelineView(.periodic(from: .now, by: 1)) { time in
                        Text(time.date.formatted(date: .omitted, time: .standard)).font(Desk.font(size: 11, design: .monospaced)).foregroundStyle(Desk.quiet)
                    }.accessibilityHidden(true)
                }
                DeskRule(vertical: true).frame(height: 16)
            }
            WorkspaceTools(store: store, compact: compact)
        }.padding(.horizontal, compact ? 6 : 14).frame(height: compact ? 44 : 48).background(Desk.header)
    }

    private func tab(_ label: String, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(Desk.font(size: 12, weight: .semibold))
                .foregroundStyle(active ? Desk.primary : Desk.secondary)
                .padding(.horizontal, 7).frame(minHeight: 29).background(active ? Desk.edge : .clear, in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier("workspace-" + label.lowercased()).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func liveBar(compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: compact ? 6 : 9) {
                PlaybackScopePicker(store: store, run: run)
                if compact { Spacer(minLength: 0) }
                transport
                if !compact {
                    DeskRule(vertical: true).frame(height: 19).padding(.horizontal, 4)
                    outputPicker
                    clearStrip
                    clearDisplay
                }
            }.frame(height: compact ? 39 : 41)
            if compact {
                HStack(spacing: 8) {
                    outputPicker
                    clearStrip
                    DeskRule(vertical: true).frame(height: 18)
                    clearDisplay
                }.frame(height: 32)
            }
        }.padding(.horizontal, compact ? 8 : 14).padding(.bottom, compact ? 2 : 0).background(Desk.panel)
    }
    private var clearStrip: some View {
        LiveClearStrip(store: store, run: run)
    }
    private var clearDisplay: some View {
        let output = store.selectedOutput
        let removal = output?.channels?.clearingMedia
        let end = removal.map { $0.beganAt.addingTimeInterval(($0.transition ?? TransitionSettings.shared.media).seconds) }
        let refreshDates = [Date()] + (end.map { [$0] } ?? [])
        return TimelineView(.explicit(refreshDates.sorted())) { tick in
            clearAllButton(output: output, active: output?.hasContent == true || end.map { tick.date < $0 } == true)
        }
    }

    private func clearAllButton(output: StudioOutput?, active: Bool) -> some View {
        return Button { if let output { run("clear_output", ["output_id": output.id]) } } label: {
            Label("Clear All", systemImage: "xmark.circle").foregroundStyle(active ? Desk.live : Desk.secondary)
                .font(Desk.font(size: 11, weight: .semibold)).fixedSize()
        }.buttonStyle(.plain)
            .disabled(!active)
            .accessibilityIdentifier("clear-selected-output")
            .accessibilityLabel("Clear all on " + (output?.name ?? "display"))
    }
    private var outputPicker: some View {
        Menu {
            ForEach(store.outputs) { output in
                Button { run("select_output", ["output_id":output.id]) } label: {
                    if output.id == store.selectedOutput?.id { Label(output.name, systemImage: "checkmark") } else { Text(output.name) }
                }
            }
        } label: {
            Label(store.selectedOutput?.name ?? "Display", systemImage: "display").font(Desk.font(size: 12, weight: .semibold))
                .foregroundStyle(Desk.accent).lineLimit(1)
        }.menuStyle(.borderlessButton).fixedSize().deskIcon("Display for layer controls and direct sends")
    }
    private var transport: some View {
        HStack(spacing: 4) {
            Button { run("step_workspace_playback", ["action": "previous_slide"]) } label: { Image(systemName:"backward.end.fill").frame(width:24,height:26) }
                .deskIcon("Previous slide").keyboardShortcut(.leftArrow,modifiers:.option)
            PrimaryPlaybackButton(run: run)
        }.buttonStyle(.plain).disabled(store.selectedOutput == nil)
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
        do { try store.perform(command,args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
private struct CompactBroadcastControl: View {
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    let open: () -> Void

    var body: some View {
        if broadcast.state != .offline || broadcast.recording {
            Button(action: open) {
                Image(systemName: broadcast.recording ? "record.circle" : "antenna.radiowaves.left.and.right")
                    .font(Desk.font(size: 14, weight: .bold))
                    .foregroundStyle(broadcast.state == .offline ? Desk.live : broadcast.state.tint)
                    .frame(width: 27, height: 32)
            }.buttonStyle(.plain).accessibilityLabel("Broadcast " + broadcast.state.rawValue + (broadcast.recording ? ", recording" : ""))
        }
    }
}
enum DeskPage: String, CaseIterable {
    case service, slides, displays
    var title: String { switch self { case .service:return "Service"; case .slides:return "Slides"; case .displays:return "Display" } }
    var symbol: String { switch self { case .service:return "list.bullet"; case .slides:return "rectangle.grid.2x2"; case .displays:return "display" } }
}
