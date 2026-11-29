import SwiftUI

struct ServiceLibraryBrowser: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var connection = PlanningCenterConnection.shared
    let run: DeskRun
    let plans: [ScheduledService]
    let selectPlan: (ScheduledService) -> Void
    let open: () -> Void
    @ObservedObject private var navigation = DeskNavigation.shared
    private var query: String { navigation.libraryQuery }
    private var scope: Scope { navigation.libraryScope == "services" ? .services : .presentations }
    @State private var hovering = false
    @ObservedObject private var browser = ServiceBrowserState.shared
    private enum Scope: String, CaseIterable { case services = "Services", presentations = "Items" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Desk.quiet)
                TextField("Search library", text: Binding(get: { query }, set: { run("set_service_sidebar", ["tab": "library", "query": $0]) })).textFieldStyle(.plain)
            }.font(.system(size: 12)).padding(8)
                .background(Desk.inset, in: RoundedRectangle(cornerRadius: 6)).padding([.horizontal,.top], 11)
            Picker("Browse library", selection: Binding(get: { scope }, set: { run("set_service_sidebar", ["tab": "library", "scope": $0 == .services ? "services" : "presentations"]) })) {
                ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(11)
            DeskRule()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if scope == .services { planList }
                    else { presentations }
                }.padding(.horizontal, 8).padding(.vertical, 10)
            }
            if scope == .presentations {
                Image(systemName: "plus.rectangle.on.rectangle")
                    .font(.caption.weight(.medium)).foregroundStyle(hovering ? Desk.accent : Desk.secondary)
                    .frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                    .accessibilityLabel("Add to \(store.service.title)")
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Desk.accent.opacity(hovering ? 1 : 0.32), style: StrokeStyle(lineWidth: 1, dash: [4])))
                    .padding(9)
                    .dropDestination(for: ServiceItemDrag.self) { values, _ in
                        guard values.count == 1, let entry = values.first else { return false }
                        reuse(entry)
                        return true
                    } isTargeted: { hovering = $0 }
            }
            DeskRule()
            if let refreshIssue = browser.calendarIssue { Text(refreshIssue).font(.caption).foregroundStyle(Desk.live).padding(.horizontal, 10) }
            HStack {
                Button {
                    run("open_workspace_view", ["view": "connections"])
                } label: {
                    Label("Connections", systemImage: "link").font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 42).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if connection.connected {
                    Button(action: refresh) { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                        .deskIcon("Refresh Planning Center calendar").disabled(browser.refreshing)
                }
            }.padding(.horizontal, 13)
        }
    }

    private func matches(_ text: String) -> Bool { browser.matches(text) }

    private func refresh() {
        Task { @MainActor in _ = try? await store.performAsync("refresh_sidebar_calendar") }
    }

    private var planList: some View {
        let matching = plans.filter { matches($0.title) }
        return VStack(alignment: .leading, spacing: 4) {
            SectionCaption(label: "Planned services").padding(.horizontal, 5).padding(.bottom, 4)
            if matching.isEmpty { noMatches }
            ForEach(matching) { plan in
                Button {
                    selectPlan(plan)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar").foregroundStyle(Desk.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plan.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                            HStack(spacing: 4) {
                                if let date = plan.day.flatMap(ServiceSchedule.date) {
                                    Text(date.formatted(.dateTime.month(.abbreviated).day()))
                                    Text("·")
                                }
                                Text(plan.source)
                            }.font(.caption2).foregroundStyle(Desk.secondary)
                        }
                        Spacer(minLength: 1)
                        if plan.id == store.service.id { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Desk.accent) }
                    }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                        .background(plan.id == store.service.id ? Desk.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var presentations: some View {
        let saved = store.savedPresentations.filter { matches($0.item.title) }
        if !saved.isEmpty || query.isEmpty {
            SectionCaption(label: "Saved items").padding(.horizontal, 5).padding(.vertical, 5)
            if saved.isEmpty {
                Image(systemName: "bookmark")
                    .font(.caption).foregroundStyle(Desk.secondary)
                    .frame(maxWidth: .infinity, minHeight: 30).contentShape(Rectangle())
                    .accessibilityLabel("Saved items")
                    .background(Desk.inset, in: RoundedRectangle(cornerRadius: 5))
                    .dropDestination(for: ServiceItemDrag.self) { entries, _ in saveDrop(entries, before: nil) }
            }
            ForEach(saved) { entry in
                entryRow(entry.item, drag: .init(itemID:entry.id, saved:true))
                    .dropDestination(for: ServiceItemDrag.self) { entries, _ in saveDrop(entries, before:entry.id) }
            }
        }
        ForEach(store.scheduledServices) { plan in
            let items = plan.items.filter { matches($0.title) }
            if !items.isEmpty {
                SectionCaption(label: plan.title).lineLimit(2).padding(.horizontal, 5).padding(.top, 8)
                ForEach(items) { item in
                    entryRow(item, drag: .init(itemID:item.id, sourceServiceID:plan.id))
                }
            }
        }
        if saved.isEmpty && !store.scheduledServices.contains(where: { $0.items.contains { matches($0.title) } }) { noMatches }
    }

    private var noMatches: some View {
        Text(query.isEmpty ? "No items yet" : "No matches").font(.caption).foregroundStyle(Desk.secondary).padding(6)
    }

    private func entryRow(_ item: ServiceItem, drag: ServiceItemDrag) -> some View {
        HStack(spacing: 7) {
            Image(systemName: itemSymbol(item.kind)).font(.caption).foregroundStyle(itemTint(item.kind)).frame(width: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                Text("\(item.slides.count) slides").font(.caption2).foregroundStyle(Desk.secondary)
            }
            Spacer(minLength: 0)
            Button { reuse(drag) } label: { Image(systemName: "plus.circle").frame(width: 24, height: 30) }
                .buttonStyle(.plain).foregroundStyle(Desk.accent).deskIcon("Add \(item.title) to \(store.service.title)")
        }.padding(.horizontal, 5).padding(.vertical, 4).contentShape(Rectangle()).draggable(drag)
            .contextMenu {
                Button("Add to current service") { reuse(drag) }
                if drag.saved {
                    Button("Remove saved copy", role: .destructive) { run("remove_library_presentation", ["library_id":drag.itemID]) }
                } else if let source = drag.sourceServiceID {
                    Button("Save to library") { run("save_library_presentation", ["source_service_id":source,"item_id":drag.itemID]) }
                }
            }
    }

    private func saveDrop(_ entries: [ServiceItemDrag], before destination: String?) -> Bool {
        guard entries.count == 1, let item = entries.first else { return false }
        if item.saved {
            let saved = store.savedPresentations
            guard let from = saved.firstIndex(where: { $0.id == item.itemID }),
                  let to = saved.firstIndex(where: { $0.id == destination }), from != to else { return false }
            run("move_library_presentation", ["library_id":item.itemID,"to_index":to])
        } else if let source = item.sourceServiceID {
            run("save_library_presentation", ["source_service_id":source,"item_id":item.itemID])
        } else { return false }
        return true
    }

    private func reuse(_ entry: ServiceItemDrag) {
        var args: JSONRecord = ["item_id":entry.itemID]
        if let source = entry.sourceServiceID, !entry.saved { args["source_service_id"] = source }
        run("reuse_presentation", args)
        open()
    }
}
