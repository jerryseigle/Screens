import SwiftUI

struct PlanningCenterImportView: View {
    @ObservedObject var store: StudioStore
    var onFinish: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var connection = PlanningCenterConnection.shared
    @State private var issue: String?
    @State private var working = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        let browser = connection.browser
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { navigate("connection") } label: {
                    Label("Connections", systemImage: "chevron.left").font(Desk.font(size: 12, weight: .semibold))
                        .foregroundStyle(Desk.accent).padding(.horizontal, 8).frame(height: 26)
                }
                    .buttonStyle(DeskRowButton(radius: 13))
                Spacer()
                if onFinish == nil { Button("Close") { dismiss() }.buttonStyle(DeskControl()).keyboardShortcut(.cancelAction) }
            }.padding(.horizontal, 14).padding(.bottom, 6)
            if working { ProgressView().progressViewStyle(.linear) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch browser.page {
                    case .connection: EmptyView()
                    case .serviceTypes:
                        Text("Choose a service type").font(.title3.bold())
                        if browser.serviceTypes.isEmpty { Text("No service types are available to this account.").foregroundStyle(.secondary) }
                        ForEach(browser.serviceTypes) { entry in
                            row(entry.name, symbol: "calendar", action: { navigate("plans", ["service_type_id": entry.id]) })
                        }
                    case .plans:
                        Button("Service types") { navigate("service_types") }.buttonStyle(DeskControl())
                        Text(browser.selectedType?.name ?? "Choose a plan").font(.title3.bold())
                        if browser.plans.isEmpty { Text("There are no plans in this service type.").foregroundStyle(.secondary) }
                        ForEach(browser.plans) { plan in
                            row(plan.name, detail: plan.dates == plan.name ? nil : plan.dates,
                                symbol: "list.bullet.rectangle", action: { navigate("preview", ["plan_id": plan.id]) })
                        }
                        if browser.cursor != nil {
                            Button("Load more plans") { navigate("more_plans") }.buttonStyle(DeskControl())
                        }
                    case .preview:
                        Button("Back to plans") { navigate("plans") }.buttonStyle(DeskControl())
                        if let preview = browser.preview {
                            Text(preview.title).font(.title3.bold())
                            Text("New items start with a title slide. Refreshing an imported plan keeps its prepared slides. Other services stay in your library.")
                                .font(.callout).foregroundStyle(.secondary)
                            ForEach(Array(preview.items.enumerated()), id: \.element.id) { index, item in
                                HStack {
                                    Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    VStack(alignment: .leading) {
                                        Text(item.title)
                                        Text(item.section).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    if let issue { Text(issue).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity).disabled(working)
            }
            if browser.page == .preview, let preview = browser.preview {
                HStack {
                    Spacer()
                    Button("Import \(preview.items.count) items") {
                        do {
                            try store.perform("import_planning_plan", ["preview_id": preview.preview_id])
                            if let onFinish { onFinish() } else { dismiss() }
                        } catch { issue = error.localizedDescription }
                    }.buttonStyle(DeskControl(primary: true))
                }
                .padding(.horizontal, 10).frame(height: 46)
                .deskGlass(in: Capsule())
                .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, Desk.panelInset)
            }
        }
        .foregroundStyle(Desk.primary).tint(Desk.accent)
        .onDisappear {
            task?.cancel()
        }
    }

    private func row(_ title: String, detail: String? = nil, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                .overlay { Desk.rounded(10).strokeBorder(Desk.edge.opacity(0.6), lineWidth: 1).allowsHitTesting(false) }
        }.buttonStyle(DeskRowButton(radius: 10))
    }

    private func navigate(_ page: String, _ args: JSONRecord = [:]) {
        run {
            var fields = args
            fields["page"] = page
            try await store.performAsync("set_planning_browser", fields)
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        issue = nil
        working = true
        task = Task { @MainActor in
            defer { working = false }
            do { try await action() }
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
