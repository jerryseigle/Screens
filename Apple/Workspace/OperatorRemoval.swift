import SwiftUI

/// Retains the exact target the volunteer is being asked to remove, even if another selection changes.
@MainActor
final class OperatorRemoval: ObservableObject {
    enum Kind: String, CaseIterable { case presentation, display }
    struct Request {
        let kind: Kind
        let id: String
        let title: String
        let serviceID: String
        let form: FormLocation?
    }

    static let shared = OperatorRemoval()
    @Published private(set) var pending: Request?

    func register(in store: StudioStore) {
        let kind = CommandField("kind", "string", "Thing being removed.", choices: Kind.allCases.map(\.rawValue))
        let id = CommandField("target_id", "string", "Presentation or display ID.")
        let form = CommandField("form", "string", "Optional form to close after removal.", required: false, choices: FormLocation.allCases.map(\.rawValue))
        let result = CommandField.structure([
            CommandField("open", "boolean", "A removal confirmation is open."),
            CommandField("kind", schema: kind.schema, required: false), CommandField("target_id", schema: id.schema, required: false), form,
            CommandField("title", "string", "Name shown in the confirmation.", required: false)
        ])
        func state() -> JSONRecord {
            guard let pending else { return ["open": false] }
            var value: JSONRecord = ["open": true, "kind": pending.kind.rawValue, "target_id": pending.id, "title": pending.title]
            if let form = pending.form { value["form"] = form.rawValue }
            return value
        }
        store.registerNativeTool(name: "get_operator_removal", description: "Read the open presentation or display removal confirmation.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "request_operator_removal", description: "Show a confirmation for deleting a presentation or removing a display. Nothing is deleted until it is confirmed.",
                                 inputs: CommandField.structure([kind, id, form]), outputSchema: result) { [weak store, self] args in
            guard let store, let kind = Kind(rawValue: args["kind"] as? String ?? ""), let id = args["target_id"] as? String else {
                throw StudioError("Choose a presentation or display.")
            }
            guard pending == nil else { throw StudioError("Finish the current removal confirmation first.") }
            let title: String
            switch kind {
            case .presentation:
                guard let item = store.service.items.first(where: { $0.id == id }) else { throw StudioError("Choose an existing presentation.") }
                title = item.title
            case .display:
                guard store.outputs.count > 1, let output = store.outputs.first(where: { $0.id == id }) else { throw StudioError("Choose a display. Keep at least one configured display.") }
                title = output.name
            }
            let form = (args["form"] as? String).flatMap(FormLocation.init(rawValue:))
            if let form, OperatorFormDrafts.shared.drafts[form]?.target["item_id"] as? String != id {
                throw StudioError("The form does not edit this presentation.")
            }
            pending = Request(kind: kind, id: id, title: title, serviceID: store.service.id, form: form)
            return state()
        }
        store.registerNativeTool(name: "resolve_operator_removal", description: "Confirm or cancel the visible removal. Supply its target ID to protect against changes by another operator.",
                                 inputs: CommandField.structure([id, CommandField("confirm", "boolean", "True removes the target; false closes the dialog.")]), outputSchema: result) { [weak store, self] args in
            guard let store, let pending, pending.id == args["target_id"] as? String else { throw StudioError("That confirmation is no longer open.") }
            if args["confirm"] as? Bool == true {
                if pending.kind == .presentation {
                    guard store.service.id == pending.serviceID else { throw StudioError("The service changed. Cancel this confirmation and choose the presentation again.") }
                    try store.perform("delete_presentation", ["item_id": pending.id])
                    if let form = pending.form, OperatorFormDrafts.shared.drafts[form]?.target["item_id"] as? String == pending.id {
                        if form == .sidebar { try store.perform("set_service_sidebar", ["tab": "service"]) }
                        else { try store.perform("open_workspace_view", ["view": "run"]) }
                    }
                } else { try store.perform("remove_output", ["output_id": pending.id]) }
            }
            self.pending = nil
            return state()
        }
    }
}

struct OperatorRemovalDialog: ViewModifier {
    let store: StudioStore
    @ObservedObject private var removal = OperatorRemoval.shared

    func body(content: Content) -> some View {
        let request = removal.pending
        return content.confirmationDialog(request?.kind == .display ? "Remove this display?" : "Remove this item and its slides?",
                                          isPresented: Binding(get: { removal.pending != nil }, set: { presenting in
            if !presenting, let request {
                // Allow the button to apply its decision before a system dismissal falls back to Cancel.
                Task { @MainActor in if removal.pending?.id == request.id { decide(false, request) } }
            }
        }), presenting: request) { request in
            Button("Remove " + request.title, role: .destructive) { decide(true, request) }
            Button("Cancel", role: .cancel) { decide(false, request) }
        } message: { request in
            if request.kind == .display { Text("This closes the output window for " + request.title + ".") }
            else { Text(request.title) }
        }
    }

    private func decide(_ confirm: Bool, _ request: OperatorRemoval.Request) {
        do { try store.perform("resolve_operator_removal", ["target_id": request.id, "confirm": confirm]) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
