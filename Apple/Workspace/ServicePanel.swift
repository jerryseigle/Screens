import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

extension Notification.Name {
    static let screensConnectionsRequested = Notification.Name("church.createit.screens.open-connections")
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
            HStack(spacing: 12) {
                tab("Service", active: !library) { browse("service") }
                tab("Library", active: library) { browse("library") }
                Spacer(minLength: 0)
                Button {
                    run("open_service_form", ["form": "new_service"])
                } label: { Image(systemName: "calendar.badge.plus") }
                    .buttonStyle(.plain).frame(width: 25, height: 34).deskIcon("Plan a new service")
            }.padding(.horizontal, 14).frame(height: 44)
            DeskRule()
            if let form = navigation.serviceForm {
                ServiceDeskFormView(store: store, form: form) { browse("service") }
                    .id(form.id)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if library {
                ServiceLibraryBrowser(store: store, run: run, plans: connection.serviceChoices(store.scheduledServices),
                                      selectPlan: { open(["service_id": $0.id]) }, open: { browse("service") })
            } else {
                titleBar
                if let calendarIssue = browser.calendarIssue { Text(calendarIssue).font(.caption).foregroundStyle(Desk.live).padding(.horizontal, 12).padding(.bottom, 8) }
                DeskRule()
                serviceOrder
                DeskRule()
                Button { run("open_service_form", ["form": "new_item"]) } label: {
                    Label("Add service item", systemImage: "plus")
                        .font(Desk.font(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 15).frame(height: 42).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .serviceDropZone(store: store, target: .library) { accept([$0], before: nil) }
            }
        }.background(Desk.panel)
        .serviceDropZone(store: store,
                         target: library ? .library : store.selectedItem.map { .append($0.id) } ?? .library,
                         section: store.selectedItem?.section ?? "Worship",
                         presentation: library ? nil : { accept([$0], before: nil) })
        .task(id: connection.connected) {
            guard connection.connected && !connection.scheduleLoaded else { return }
            _ = try? await store.performAsync("refresh_sidebar_calendar")
        }
    }

    private func tab(_ name: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(Desk.font(size: 13, weight: active ? .bold : .medium))
                .foregroundStyle(active ? Desk.primary : Desk.secondary)
                .frame(height: 43)
                .overlay(alignment: .bottom) {
                    Capsule().fill(Desk.accent).frame(height: 2).opacity(active ? 1 : 0)
                        .operatorFeedback(for: active)
                }
        }.buttonStyle(.plain).accessibilityIdentifier("sidebar-" + name.lowercased())
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var titleBar: some View {
        let plans = connection.serviceChoices(store.scheduledServices)
        let index = plans.firstIndex { $0.id == store.service.id } ?? 0
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(store.service.providerName, systemImage: "calendar")
                    .font(Desk.font(size: 10, weight: .semibold)).foregroundStyle(Desk.secondary)
                Spacer(minLength: 0)
                if browser.opening { ProgressView().controlSize(.small) }
                HStack(spacing: 0) {
                    arrow("Previous service", "chevron.left", enabled: index > 0) { open(["direction": "previous"]) }
                    arrow("Next service", "chevron.right", enabled: index + 1 < plans.count) { open(["direction": "next"]) }
                }
            }
            Text(store.service.title).accessibilityIdentifier("active-service-name").font(Desk.font(size: 20, weight: .semibold))
                .tracking(-0.65).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 5) {
                if let day = store.service.scheduledDate.flatMap(ServiceSchedule.date) {
                    Text(day.formatted(.dateTime.month(.abbreviated).day())).fontWeight(.semibold)
                    Text("·")
                }
                Text("\(store.service.items.count) items")
                Spacer()
                Button { run("open_service_form", ["form": "service_details"]) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).deskIcon("Edit service details")
            }.font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func arrow(_ title: String, _ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(Desk.font(size: 10, weight: .bold)).frame(width: 23, height: 24) }
            .buttonStyle(.plain).disabled(!enabled || browser.opening).opacity(enabled ? 1 : 0.35).deskIcon(title)
    }

    private func open(_ args: JSONRecord) {
        Task { @MainActor in _ = try? await store.performAsync("open_sidebar_service", args) }
    }

    private var serviceOrder: some View {
        let slideID = playback.currentSlideID(in: store)
        let liveItem = slideID.flatMap { id in store.service.items.first { item in item.slides.contains { $0.id == id } }?.id }
        let nextItem = liveItem.flatMap { store.service.playableItem(after: $0)?.id }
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
                    SectionCaption(label: items.first?.section ?? "").padding(.horizontal, 13)
                        .padding(.top, 16).padding(.bottom, 5)
                    ForEach(items) { item in
                        itemRow(item, live: item.id == liveItem, next: item.id == nextItem)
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
                    .foregroundStyle(selected ? Desk.accent : itemTint(item.kind))
                    .font(Desk.font(size: 12, weight: .semibold)).frame(width: 15)
                Text(item.title).font(Desk.font(size: 12.5, weight: selected ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if live || next {
                    Text(live ? "LIVE" : "NEXT")
                        .font(Desk.font(size: 9, weight: .bold)).tracking(0.4).fixedSize()
                        .foregroundStyle(live ? Desk.live : Desk.next)
                        .operatorFeedback(for: live)
                }
            }.padding(.horizontal, 8).frame(minHeight: 32)
                .background {
                    RoundedRectangle(cornerRadius: 6).fill(selected ? Desk.selected : .clear)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Desk.accent.opacity(0.23) : .clear))
                        .operatorFeedback(for: selected)
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.horizontal, 6).padding(.vertical, 1)
            .contextMenu {
                Button("Edit item details") { run("open_service_form", ["form": "item_details", "item_id": item.id]) }
                ApplyThemeMenu(store: store, target: ["item_id": item.id], run: run)
                Toggle("Play as Announcement", isOn: Binding(get: { item.playsAsAnnouncement }, set: { enabled in
                    let mode: AnnouncementMode = enabled ? .include : .exclude
                    run("edit_presentation", ["item_id": item.id, "announcement_mode": mode.rawValue])
                }))
                Button("Save to library") { run("save_library_presentation", ["item_id":item.id]) }
                if let index = store.service.items.firstIndex(where: { $0.id == item.id }) {
                    Button("Move earlier") { run("move_presentation", ["item_id": item.id, "to_index": index - 1]) }.disabled(index == 0)
                    Button("Move later") { run("move_presentation", ["item_id": item.id, "to_index": index + 1]) }.disabled(index + 1 == store.service.items.count)
                }
            }.accessibilityLabel(item.title).accessibilityValue(live ? "Live" : next ? "Next" : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
