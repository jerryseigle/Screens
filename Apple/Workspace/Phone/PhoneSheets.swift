#if os(iOS)
import SwiftUI

/// A page open over the iPhone layout: the service, the displays, or what opens as a window on Mac and iPad.
struct PhoneSheet: View {
    @ObservedObject var store: StudioStore
    let sheet: PhoneLayout.Sheet
    let run: DeskRun
    @ObservedObject private var files = ServiceFiles.shared

    var body: some View {
        Group {
            switch sheet {
            case .settings: SettingsWindowView(store: store).presentationDragIndicator(.hidden)
            case .streamChat: StreamChatWindow(store: store).presentationDragIndicator(.visible)
            case .askAI: AskAIPanel(store: store, run: run).padding(.top, 8).background { DeskBackdrop().ignoresSafeArea() }.presentationDragIndicator(.visible)
            case .about: AboutWindowScene().presentationDragIndicator(.visible)
            case .service: page("Service") { PhoneServicePage(store: store, run: run) }
            // Clearing is a small pop-up over the Clear button, which PhoneWorkspace draws.
            case .clear: EmptyView()
            case .controlsOrder: page("Change Order") { PhoneControlsOrder(run: run) }
            case .displays: page("Displays") { PhoneDisplaysPage(store: store, run: run) }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.slideObjectMedia, store.service.media)
        // iOS shows an alert only from the page on top, so a problem that comes up here is shown here. Settings has its own.
        .alert("Screens", isPresented: Binding(get: { sheet != .settings && files.issue != nil }, set: { _ in })) {
            Button("OK") { run("dismiss_workspace_alert", [:]) }
        } message: { Text(files.issue ?? "") }
    }

    private func page(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack {
            content()
                .background { DeskBackdrop().ignoresSafeArea() }
                .foregroundStyle(Desk.primary).tint(Desk.accent)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { run("show_phone_sheet", ["sheet": "none"]) }.fontWeight(.semibold) }
                }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }
}

/// The workspace, the order of the open service, and the other services.
private struct PhoneServicePage: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    @ObservedObject private var browser = ServiceBrowserState.shared
    @ObservedObject private var connection = PlanningCenterConnection.shared

    var body: some View {
        let cues = CueHighlights(store: store, playback: playback)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WorkspaceSwitcher(run: run).padding(.horizontal, -12)
                group(store.service.title) {
                    ForEach(store.service.items) { item in
                        row(symbol: itemSymbol(item.kind), tint: itemTint(item.kind), title: item.title, detail: item.chosenArrangement?.name) {
                            // The slides come to this item once they are back in view.
                            run("open_phone_tab", ["tab": "slides"])
                            run("show_phone_sheet", ["sheet": "none"])
                            run("select_item", ["item_id": item.id])
                        } trailing: {
                            if item.id == cues.currentItem { DeskPill(text: "LIVE", color: Desk.live, filled: true, label: Desk.label(on: .live)) }
                            else if item.id == cues.nextItem { DeskPill(text: "NEXT", color: Desk.next) }
                        }
                    }
                    if store.service.items.isEmpty { note("This service is empty.") }
                }
                group("Services") {
                    if let issue = browser.calendarIssue { note(issue) }
                    ForEach(connection.serviceChoices(store.scheduledServices)) { service in
                        let open = service.id == store.service.id
                        row(symbol: "calendar", tint: Desk.secondary, title: service.title, detail: day(service)) {
                            if !open { run("open_sidebar_service", ["service_id": service.id]) }
                        } trailing: {
                            if open { Image(systemName: "checkmark").font(Desk.font(size: 14, weight: .semibold)).foregroundStyle(Desk.accent) }
                        }
                        .disabled(browser.opening)
                    }
                }
            }
            .padding(16)
        }
        .overlay { if browser.opening { ProgressView().controlSize(.large) } }
        .task(id: connection.connected) {
            guard connection.connected && !connection.scheduleLoaded else { return }
            _ = try? await store.performAsync("refresh_sidebar_calendar")
        }
    }

    private func day(_ service: ScheduledService) -> String {
        guard let date = service.day.flatMap(ServiceSchedule.date) else { return service.source }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " · " + service.source
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Desk.font(size: 14)).foregroundStyle(Desk.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(14)
    }

    private func group(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Desk.font(size: 16, weight: .semibold)).padding(.leading, 4)
            VStack(spacing: 0, content: rows).deskCard(padding: 4)
        }
    }

    private func row(symbol: String, tint: Color, title: String, detail: String?, action: @escaping () -> Void, @ViewBuilder trailing: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(Desk.font(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Desk.font(size: 15.5, weight: .medium)).foregroundStyle(Desk.primary).lineLimit(1)
                    if let detail { Text(detail).font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary).lineLimit(1) }
                }
                Spacer(minLength: 6)
                trailing()
            }
            .padding(.horizontal, 10).frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(DeskRowButton(radius: 10))
    }
}

/// Every display as its screen shows it, where slides are sent, and which computer is being run.
private struct PhoneDisplaysPage: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MacStrips(run: run).padding(.horizontal, -8)
                sendTo
                ForEach(store.outputs) { output in card(output) }
                Button { run("open_settings", ["page": "displays"]) } label: { Label("Set up displays", systemImage: "gearshape") }
                    .buttonStyle(PhoneButton())
            }
            .padding(16)
        }
    }

    private var sendTo: some View {
        let one = playback.scope == .selectedOutput
        return Menu {
            MenuCheckChoice(title: PlaybackScope.service.destination(in: store).label, checked: !one) { run("set_playback_scope", ["scope": PlaybackScope.service.rawValue]) }
            Section("Send only to") {
                ForEach(store.outputs) { output in
                    MenuCheckChoice(title: output.name, checked: one && output.id == store.selectedOutput?.id) {
                        run("select_output", ["output_id": output.id])
                        run("set_playback_scope", ["scope": PlaybackScope.selectedOutput.rawValue])
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text("Send slides to").foregroundStyle(Desk.secondary)
                Spacer(minLength: 8)
                Text(playback.scope.destination(in: store).label).fontWeight(.semibold).foregroundStyle(Desk.accent).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 10, weight: .bold)).foregroundStyle(Desk.accent)
            }
            .font(Desk.font(size: 15)).padding(.horizontal, 14).frame(minHeight: 50).deskCard(padding: 0).contentShape(Rectangle())
        }
        .accessibilityIdentifier("phone-send-to")
    }

    private func card(_ output: StudioOutput) -> some View {
        let selected = output.id == store.selectedOutput?.id
        let status = OutputCardStatus(output: output, route: other.route(output.id), broadcastOutputID: other.onAirOutputID)
        let onAir = status == .live
        return VStack(alignment: .leading, spacing: 10) {
            Button { run("select_output", ["output_id": output.id]) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Desk.accent : Desk.quiet)
                        Text(output.name).fontWeight(.semibold).lineLimit(1)
                        Spacer(minLength: 6)
                        DeskPill(text: status.rawValue, color: onAir ? Desk.live : status == .clear ? Desk.quiet : Desk.accent, filled: onAir, label: Desk.label(on: .live))
                    }
                    .font(Desk.font(size: 16))
                    Color.black.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { OutputSurface(output: output) }.clipped()
                        .deskPreviewFrame(ring: onAir ? Desk.live : nil, emphasized: onAir, radius: 11)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(output.name + ": " + output.contentSummary).accessibilityAddTraits(selected ? .isSelected : [])
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(output.contentSummary).font(Desk.font(size: 13.5, weight: .medium)).lineLimit(1)
                    if let label = other.routeLabel(output.id) { Text(label).font(Desk.font(size: 12)).foregroundStyle(Desk.quiet).lineLimit(1) }
                }
                Spacer(minLength: 6)
                Button("Clear") { run("clear_output", ["output_id": output.id]) }
                    .buttonStyle(PhoneButton(tint: Desk.live)).frame(width: 90).disabled(!output.canClearAll(at: .now))
            }
        }
        .deskCard(padding: 12, highlight: selected ? Desk.accent : nil)
    }
}
#endif
