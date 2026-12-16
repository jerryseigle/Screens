import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

extension Notification.Name {
    static let screensConnectionsRequested = Notification.Name("com.churchpolished.screens.open-connections")
}

struct ServiceItemDrag: Transferable, Codable {
    var itemID: String
    var sourceServiceID: String?
    var saved = false

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: SidebarFiles.itemType)
    }
}

struct ServicePanel: View {
    @ObservedObject private var playback = PlaybackButtonSettings.shared
    @ObservedObject var store: StudioStore
    @ObservedObject private var connection = PlanningCenterConnection.shared
    let run: DeskRun
    let show: ShowDeskSheet
    let choose: (ServiceItem) -> Void
    @ObservedObject private var navigation = DeskNavigation.shared
    private var library: Bool { navigation.library }
    private func browse(_ tab: String) { run("set_service_sidebar", ["tab": tab]) }
    @ObservedObject private var browser = ServiceBrowserState.shared

    private var sections: [[ServiceItem]] {
        store.service.items.reduce(into: [[ServiceItem]]()) { sections, item in
            if sections.last?.last?.section == item.section { sections[sections.count - 1].append(item) }
            else { sections.append([item]) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceSwitcher(run: run)
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    DeskTab(title: "Service", active: !library, identifier: "sidebar-service") { browse("service") }
                    DeskTab(title: "Library", active: library, identifier: "sidebar-library") { browse("library") }
                }.deskTabTrack()
                Spacer(minLength: 0)
                Button {
                    run("open_service_form", ["form": "new_service"])
                } label: { Image(systemName: "calendar.badge.plus") }
                    .buttonStyle(DeskIconButton()).deskIcon("Plan a new service")
            }.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8)
            if let form = navigation.serviceForm {
                ServiceDeskFormView(store: store, form: form) { browse("service") }
                    .id(form.id)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if library {
                ServiceLibraryBrowser(store: store, run: run, plans: connection.serviceChoices(store.scheduledServices),
                                      selectPlan: { open(["service_id": $0.id]) }, open: { browse("service") })
            } else {
                titleBar
                if let calendarIssue = browser.calendarIssue { Text(calendarIssue).font(.caption).foregroundStyle(Desk.live).padding(.horizontal, 14).padding(.bottom, 8) }
                DeskRule().padding(.horizontal, 12)
                serviceOrder
                #if os(macOS)
                // Trial on native-sidebar: the clock and Coming Up sit under the service, so the toolbar has room
                // for the live controls.
                DeskRule().padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 6) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(OperatorClock.text(at: context.date))
                            .font(.system(size: OperatorAppearance.shared.number(.toolbarClockSize), weight: .medium).monospacedDigit())
                            .foregroundStyle(Desk.secondary)
                            .accessibilityLabel("Clock").accessibilityIdentifier("workspace-clock")
                    }
                    ComingUpStrip(store: store, plain: true, named: true, run: run)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15).padding(.vertical, 8)
                #endif
                DeskRule().padding(.horizontal, 12)
                Button { run("open_service_form", ["form": "new_item"]) } label: {
                    Label("Add service item", systemImage: "plus")
                        .font(Desk.font(size: 12, weight: .medium)).foregroundStyle(Desk.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
                }.buttonStyle(DeskRowButton()).padding(6)
                .serviceDropZone(store: store, target: .library) { accept([$0], before: nil) }
            }
        }
        .serviceDropZone(store: store,
                         target: library ? .library : store.selectedItem.map { .append($0.id) } ?? .library,
                         section: store.selectedItem?.section ?? "Worship",
                         presentation: library ? nil : { accept([$0], before: nil) })
        .task(id: connection.connected) {
            guard connection.connected && !connection.scheduleLoaded else { return }
            _ = try? await store.performAsync("refresh_sidebar_calendar")
        }
    }

    private var titleBar: some View {
        let plans = connection.serviceChoices(store.scheduledServices)
        let adjacent = browser.neighbors(of: store.service.id, in: plans)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Label(store.service.providerName, systemImage: "calendar")
                    .font(Desk.font(size: 10.5, weight: .semibold)).foregroundStyle(Desk.quiet).lineLimit(1)
                Spacer(minLength: 0)
                if browser.opening { ProgressView().controlSize(.small) }
                HStack(spacing: 0) {
                    arrow("Previous service", "chevron.left", enabled: adjacent.previous != nil) { open(["direction": "previous"]) }
                    arrow("Next service", "chevron.right", enabled: adjacent.next != nil) { open(["direction": "next"]) }
                }
            }
            Text(store.service.title).accessibilityIdentifier("active-service-name").font(Desk.font(size: 18, weight: .semibold))
                .tracking(-0.3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 5) {
                if let day = store.service.scheduledDate.flatMap(ServiceSchedule.date) {
                    Text(day.formatted(.dateTime.month(.abbreviated).day())).fontWeight(.semibold)
                    Text("·")
                }
                Text("\(store.service.items.count) items")
                Spacer()
                Button { run("open_service_form", ["form": "service_details"]) } label: { Image(systemName: "pencil") }
                    .buttonStyle(DeskIconButton(size: 24)).deskIcon("Edit service details")
            }.font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
        }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 4).padding(.bottom, 8)
    }

    private func arrow(_ title: String, _ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(Desk.font(size: 10, weight: .bold)) }
            .buttonStyle(DeskIconButton(size: 24)).disabled(!enabled || browser.opening).deskIcon(title)
    }

    private func open(_ args: JSONRecord) {
        Task { @MainActor in _ = try? await store.performAsync("open_sidebar_service", args) }
    }

    private var serviceOrder: some View {
        let cues = CueHighlights(store: store, playback: playback)
        return ScrollView {
            if store.service.items.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Empty service").font(.headline)
                    Text("Add the first item here, or open Library to reuse a presentation.")
                        .font(.caption).foregroundStyle(Desk.secondary)
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections, id: \.first?.id) { items in
                    SectionCaption(label: items.first?.section ?? "").padding(.horizontal, 15)
                        .padding(.top, 14).padding(.bottom, 4)
                    ForEach(items) { item in
                        itemRow(item, live: item.id == cues.currentItem, next: item.id == cues.nextItem)
                            .draggable(ServiceItemDrag(itemID: item.id, sourceServiceID: store.service.id))
                            .serviceDropZone(store: store, target: .append(item.id), section: item.section) { accept([$0], before: item) }
                    }
                }
            }.padding(.bottom, 12)
        }.frame(maxHeight: .infinity)
    }

    private func accept(_ entries: [ServiceItemDrag], before item: ServiceItem?) -> Bool {
        guard entries.count == 1, let entry = entries.first else { return false }
        if entry.sourceServiceID == store.service.id && !entry.saved {
            guard entry.itemID != item?.id, let from = store.service.items.firstIndex(where: { $0.id == entry.itemID }) else { return false }
            let destination = item.flatMap { target in store.service.items.firstIndex { $0.id == target.id } } ?? store.service.items.count
            let index = destination - (destination > from ? 1 : 0)
            var args: JSONRecord = ["item_id": entry.itemID, "to_index": index]
            if let item { args["section"] = item.section }
            run("move_presentation", args)
        } else {
            var args: JSONRecord = ["item_id":entry.itemID]
            if let source = entry.sourceServiceID, !entry.saved { args["source_service_id"] = source }
            if let item { args["before_id"] = item.id }
            run("reuse_presentation", args)
        }
        return true
    }

    private func itemRow(_ item: ServiceItem, live: Bool, next: Bool) -> some View {
        let selected = store.selectedItem?.id == item.id
        return Button { choose(item) } label: {
            HStack(spacing: 8) {
                Image(systemName: itemSymbol(item.kind))
                    .foregroundStyle(itemTint(item.kind))
                    .font(Desk.font(size: 12, weight: .semibold)).frame(width: 16)
                Text(item.title).font(Desk.font(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Desk.primary : Desk.primary.opacity(0.88)).lineLimit(1)
                if let arrangement = item.chosenArrangement {
                    Text(arrangement.name).font(Desk.font(size: 11)).foregroundStyle(Desk.quiet).lineLimit(1)
                        .help("Plays in the \(arrangement.name) arrangement")
                }
                Spacer(minLength: 0)
                if live || next {
                    DeskPill(text: live ? "LIVE" : "NEXT", color: live ? Desk.live : Desk.next, filled: live,
                             label: Desk.label(on: .live))
                        .operatorFeedback(for: live)
                }
            }.padding(.horizontal, 9).frame(minHeight: 32)
                .contentShape(Rectangle())
        }.buttonStyle(DeskRowButton(selected: selected)).padding(.horizontal, 6).padding(.vertical, 1)
            .contextMenu {
                Button("Edit item details") { run("open_service_form", ["form": "item_details", "item_id": item.id]) }
                ApplyThemeMenu(store: store, target: ["item_id": item.id], run: run)
                Toggle("Play as Announcement", isOn: Binding(get: { item.playsAsAnnouncement }, set: { enabled in
                    let mode: AnnouncementMode = enabled ? .include : .exclude
                    run("edit_presentation", ["item_id": item.id, "announcement_mode": mode.rawValue])
                }))
                if let arrangements = item.arrangements, !arrangements.isEmpty {
                    Menu("Arrangement") {
                        Toggle("Master", isOn: Binding(get: { item.arrangementID == nil }, set: { if $0 { run("choose_arrangement", ["item_id": item.id, "arrangement_id": ""]) } }))
                        ForEach(arrangements) { arrangement in
                            Toggle(arrangement.name, isOn: Binding(get: { item.arrangementID == arrangement.id },
                                                                   set: { if $0 { run("choose_arrangement", ["item_id": item.id, "arrangement_id": arrangement.id]) } }))
                        }
                    }
                }
                Button("Save to library") { run("save_library_presentation", ["item_id":item.id]) }
                if let index = store.service.items.firstIndex(where: { $0.id == item.id }) {
                    Button("Move earlier") { run("move_presentation", ["item_id": item.id, "to_index": index - 1]) }.disabled(index == 0)
                    Button("Move later") { run("move_presentation", ["item_id": item.id, "to_index": index + 1]) }.disabled(index + 1 == store.service.items.count)
                }
            }.accessibilityLabel(item.title).accessibilityValue(live ? "Live" : next ? "Next" : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
