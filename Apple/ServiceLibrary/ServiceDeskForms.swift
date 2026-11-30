import SwiftUI

enum ServiceDeskForm: Identifiable {
    case newService, serviceDetails, newItem, itemDetails(ServiceItem)

    var id: String {
        switch self {
        case .newService: return "new-service"
        case .serviceDetails: return "service-details"
        case .newItem: return "new-item"
        case .itemDetails(let item): return "item-" + item.id
        }
    }
}

struct ServiceDeskFormView: View {
    @ObservedObject var store: StudioStore
    let form: ServiceDeskForm
    let close: () -> Void
    @ObservedObject private var drafts = OperatorFormDrafts.shared
    @State private var problem: String?
    @FocusState private var focus: Bool

    private func fieldBinding<T>(_ key: String, _ fallback: T) -> Binding<T> {
        drafts.binding(key, default: fallback, at: .sidebar, store: store)
    }
    private var scheduled: Binding<Bool> { fieldBinding("scheduled", false) }
    private var day: Binding<Date> {
        let key = fieldBinding("scheduled_date", "")
        return Binding(get: { ServiceSchedule.date(key.wrappedValue) ?? .now },
                       set: { key.wrappedValue = ServiceSchedule.key($0) })
    }
    private var isService: Bool {
        switch form { case .newService, .serviceDetails: return true; default: return false }
    }
    private var heading: String {
        switch form {
        case .newService: return "Plan a service"
        case .serviceDetails: return "Service details"
        case .newItem: return "Add an item"
        case .itemDetails: return "Item details"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: close) {
                    Label("Back", systemImage: "chevron.left").font(Desk.font(size: 12, weight: .semibold))
                        .foregroundStyle(Desk.accent).padding(.horizontal, 7).frame(height: 26)
                }
                    .buttonStyle(DeskRowButton(radius: 13)).padding(.leading, -7)
                DeskSymbolTile(symbol: isService ? "calendar.badge.plus" : "rectangle.stack.badge.plus", size: 40)
                Text(heading).font(Desk.font(size: 17, weight: .semibold)).tracking(-0.2)
                field(isService ? "Service name" : "Item name") {
                    TextField(isService ? "Sunday Gathering" : "Opening song", text: fieldBinding("title", ""))
                        .accessibilityIdentifier("service-form-name")
                        .focused($focus).onSubmit(save)
                }
                if isService {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("Schedule a date", isOn: scheduled).toggleStyle(.switch).controlSize(.small)
                        if scheduled.wrappedValue { DatePicker("Service date", selection: day, displayedComponents: .date).labelsHidden() }
                    }
                } else {
                    field("Section") { TextField("Worship", text: fieldBinding("section", "")) }
                    field("Item type") {
                        Picker("Item type", selection: fieldBinding("kind", ItemKind.song.rawValue)) {
                            ForEach(ItemKind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
                        }.labelsHidden()
                    }
                }
                if let problem { Text(problem).font(.caption).foregroundStyle(Desk.live) }
                Button(isNew ? "Create " + (isService ? "service" : "item") : "Save changes", action: save)
                    .buttonStyle(DeskControl(primary: true))
                    .disabled(fieldBinding("title", "").wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if case .itemDetails(let item) = form {
                    Button("Remove from service", role: .destructive) {
                        do { try store.perform("request_operator_removal", ["kind": "presentation", "target_id": item.id, "form": "sidebar"]) }
                        catch { problem = error.localizedDescription }
                    }.font(.caption).buttonStyle(.plain).foregroundStyle(Desk.live)
                }
            }.padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        }.textFieldStyle(.roundedBorder).onAppear { focus = true }
    }

    private var isNew: Bool {
        switch form { case .newService, .newItem: return true; default: return false }
    }

    private func field<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Desk.secondary)
            content()
        }
    }

    private func save() {
        do {
            try store.perform("submit_operator_form", ["location": "sidebar"])
        } catch { problem = error.localizedDescription }
    }
}
