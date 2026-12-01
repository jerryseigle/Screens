import SwiftUI

struct DeskEditorSheet: View {
    @ObservedObject var store: StudioStore
    let sheet: DeskSheet

    var body: some View {
        switch sheet {
        case .editSlide(let slide):
            SlideEditor(store: store, slide: slide)
        case .addSlide:
            SlideEditorWorkspace(store: store, done: { _ = try? store.perform("open_workspace_view", ["view": "run"]) })
        case .addItem:
            ItemForm(store: store, mode: .item(nil), title: "Add service item", label: "Title")
        case .editItem(let item):
            ItemForm(store: store, mode: .item(item), title: "Edit service item", label: "Title")
        case .addOutput:
            ItemForm(store: store, mode: .output(nil), title: "Add display", label: "Display name")
        case .renameOutput(let output):
            ItemForm(store: store, mode: .output(output), title: "Rename display", label: "Display name")
        case .saveLook:
            ItemForm(store: store, mode: .look, title: "Save current Look", label: "Look name")
        case .renameLook:
            ItemForm(store: store, mode: .look, title: "Rename Look", label: "Look name")
        case .renameService:
            ItemForm(store: store, mode: .service, title: "Rename service", label: "Service title")
        case .newService:
            ItemForm(store: store, mode: .newService, title: "New blank service", label: "Service title")
        }
    }
}

private enum ItemFormMode {
    case service, newService, item(ServiceItem?), output(StudioOutput?), look
}

private struct ItemForm: View {
    @ObservedObject var store: StudioStore
    let mode: ItemFormMode
    let title: String
    let label: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deskClose) private var deskClose
    private func close() {
        if case .look = mode {
            do { try store.perform("open_workspace_view", ["view": "looks"]) }
            catch { drafts.setIssue(error.localizedDescription, at: .workspace) }
        } else if let deskClose { deskClose() } else { dismiss() }
    }
    @ObservedObject private var drafts = OperatorFormDrafts.shared

    private var value: Binding<String> {
        switch mode {
        case .look, .output: return fieldBinding("name", "")
        default: return fieldBinding("title", "")
        }
    }
    private func fieldBinding<T>(_ key: String, _ fallback: T) -> Binding<T> {
        drafts.binding(key, default: fallback, at: .workspace, store: store)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetControls(title: title, saveTitle: saveTitle, cancel: close, save: save)
                DeskRule()
                VStack(alignment: .leading, spacing: 16) {
                    field(label) { TextField(label, text: value) }
                    if case .newService = mode {
                        Text("The new service will appear in your service library.")
                            .font(.callout).foregroundStyle(Desk.secondary)
                    }
                    if case .item = mode {
                        field("Section") { TextField("Worship", text: fieldBinding("section", "")) }
                        field("Item type") {
                            Picker("Item type", selection: fieldBinding("kind", ItemKind.song.rawValue)) {
                                ForEach(ItemKind.allCases, id: \.self) { kind in
                                    Label(kind.rawValue.capitalized, systemImage: itemSymbol(kind)).tag(kind.rawValue)
                                }
                            }.labelsHidden()
                        }
                    }
                    if let errorMessage = drafts.drafts[.workspace]?.issue { Text(errorMessage).font(.callout).foregroundStyle(Desk.live) }
                    if case .item(let item?) = mode {
                        Button("Delete service item", role: .destructive) {
                            do { try store.perform("request_operator_removal", ["kind": "presentation", "target_id": item.id, "form": "workspace"]) }
                            catch { drafts.setIssue(error.localizedDescription, at: .workspace) }
                        }.buttonStyle(DeskControl())
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
            .deskCard(padding: 0)
            .frame(maxWidth: 520)
            .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Desk.primary)
        .tint(Desk.accent)
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var saveTitle: String {
        if case .newService = mode { return "Create" }
        return "Save"
    }

    private func save() {
        do { try store.perform("submit_operator_form", ["location": "workspace"]) }
        catch { drafts.setIssue(error.localizedDescription, at: .workspace) }
    }


}

private struct SheetControls: View {
    let title: String
    var saveTitle = "Save"
    let cancel: () -> Void
    let save: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(Desk.font(size: 16, weight: .semibold)).tracking(-0.2).lineLimit(1)
            Spacer(minLength: 3)
            Button("Cancel", action: cancel).buttonStyle(DeskControl()).keyboardShortcut(.cancelAction)
            Button(saveTitle, action: save).buttonStyle(DeskControl(primary: true)).keyboardShortcut("s", modifiers: .command)
        }.padding(.horizontal, 18).padding(.vertical, 13)
    }
}

private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.secondary)
        content()
    }
}

private struct SlideEditor: View {
    @ObservedObject var store: StudioStore
    let slide: StudioSlide
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SlideEditorWorkspace(store: store, done: { dismiss() })
            .onAppear {
                if store.selectedSlide?.id != slide.id { _ = try? store.perform("select_slide", ["slide_id": slide.id]) }
            }
    }
}
