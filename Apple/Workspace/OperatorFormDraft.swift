import SwiftUI

enum FormLocation: String, CaseIterable { case sidebar, workspace }

/// Keeps the unsaved contents of the two operator forms separate from service and output data.
@MainActor
final class OperatorFormDrafts: ObservableObject {
    static let shared = OperatorFormDrafts()

    struct Draft {
        let serviceID: String
        let command: String
        var values: JSONRecord
        var target: JSONRecord = [:]
        var returnView = DeskDestination.run
        var issue: String?

        func saveEnabled(at location: FormLocation) -> Bool {
            location == .workspace || !(values["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    @Published private(set) var drafts: [FormLocation: Draft] = [:]

    func setIssue(_ message: String, at location: FormLocation) {
        drafts[location]?.issue = message
    }

    func cancel(_ location: FormLocation) { drafts.removeValue(forKey: location) }

    func open(_ form: ServiceDeskForm, store: StudioStore) {
        let id = store.service.id
        let today = ServiceSchedule.key(.now)
        let draft: Draft
        switch form {
        case .newService:
            draft = Draft(serviceID: id, command: "new_service", values: ["title": "", "scheduled": true, "scheduled_date": today])
        case .serviceDetails:
            draft = Draft(serviceID: id, command: "rename_service", values: ["title": store.service.title, "scheduled": store.service.scheduledDate != nil, "scheduled_date": store.service.scheduledDate ?? today])
        case .newItem, .itemDetails:
            let item: ServiceItem?
            if case .itemDetails(let original) = form { item = original } else { item = nil }
            draft = Self.itemDraft(item, store: store)
        }
        drafts[.sidebar] = draft
    }

    func open(_ sheet: DeskSheet, store: StudioStore) {
        let id = store.service.id
        let draft: Draft
        switch sheet {
        case .newService: draft = Draft(serviceID: id, command: "new_service", values: ["title": "Untitled service"])
        case .renameService: draft = Draft(serviceID: id, command: "rename_service", values: ["title": store.service.title])
        case .addItem: draft = Self.itemDraft(nil, store: store)
        case .editItem(let item): draft = Self.itemDraft(item, store: store)
        case .addOutput: draft = Draft(serviceID: id, command: "add_output", values: ["name": ""])
        case .renameOutput(let output):
            draft = Draft(serviceID: id, command: "rename_output", values: ["name": output.name], target: ["output_id": output.id])
        case .saveLook:
            draft = Draft(serviceID: id, command: "save_look_preset", values: ["name": ""], returnView: .looks)
        case .renameLook(let look):
            draft = Draft(serviceID: id, command: "rename_look_preset", values: ["name": look.name], target: ["preset_id": look.id], returnView: .looks)
        case .addSlide, .editSlide: return // The workspace handles these directly in the slide editor.
        }
        drafts[.workspace] = draft
    }

    private static func itemDraft(_ item: ServiceItem?, store: StudioStore) -> Draft {
        Draft(serviceID: store.service.id, command: item == nil ? "create_presentation" : "edit_presentation",
              values: ["title": item?.title ?? "", "kind": (item?.kind ?? .song).rawValue,
                       "section": item?.section ?? store.selectedItem?.section ?? "Service"],
              target: item.map { ["item_id": $0.id] } ?? [:])
    }

    func binding<T>(_ key: String, default fallback: T, at location: FormLocation, store: StudioStore) -> Binding<T> {
        Binding(get: { self.drafts[location]?.values[key] as? T ?? fallback }, set: { value in
            do { try store.perform("set_operator_form_draft", ["location": location.rawValue, key: value]) }
            catch { self.setIssue(error.localizedDescription, at: location) }
        })
    }

    func register(in store: StudioStore) {
        let locationField = CommandField("location", "string", "Service sidebar form or center workspace form.", choices: FormLocation.allCases.map(\.rawValue))
        let fieldDefinitions = [
            CommandField("title", "string", "Service or presentation title.", required: false),
            CommandField("name", "string", "Display or Look name.", required: false),
            CommandField("section", "string", "Service section.", required: false),
            CommandField("kind", "string", "Presentation type.", required: false, choices: ItemKind.allCases.map(\.rawValue)),
            CommandField("scheduled", "boolean", "Whether to schedule this service.", required: false),
            CommandField("scheduled_date", "string", "Local calendar day as YYYY-MM-DD.", required: false)
        ]
        let result = CommandField.structure(fieldDefinitions + [
            locationField, CommandField("save_command", "string", "Operation that saving this form performs."),
            CommandField("service_id", "string", "Service active when the form was opened."),
            CommandField("save_enabled", "boolean", "The Create or Save button is enabled in this form."),
            CommandField("issue", "string", "The message currently shown in the form.", required: false),
            CommandField("item_id", "string", "Presentation being edited.", required: false),
            CommandField("output_id", "string", "Display being edited.", required: false),
            CommandField("preset_id", "string", "Look being renamed.", required: false)
        ])
        func lookup(_ args: JSONRecord) throws -> (FormLocation, Draft) {
            guard let location = FormLocation(rawValue: args["location"] as? String ?? ""), let draft = drafts[location] else {
                throw StudioError("Open a form with open_service_form or open_workspace_form first.")
            }
            return (location, draft)
        }
        func state(_ draft: Draft, _ location: FormLocation) -> JSONRecord {
            var fields = draft.values.merging(draft.target) { _, value in value }.merging([
                "location": location.rawValue, "save_command": draft.command, "service_id": draft.serviceID, "save_enabled": draft.saveEnabled(at: location)
            ]) { _, value in value }
            fields["issue"] = draft.issue
            return fields
        }
        store.registerNativeTool(name: "get_operator_form_draft", description: "Read the values currently typed in an unsaved service, presentation, display or Look form.",
                                 inputs: CommandField.structure([locationField]), outputSchema: result, readOnly: true) { args in
            let (location, draft) = try lookup(args)
            return state(draft, location)
        }
        store.registerNativeTool(name: "set_operator_form_draft", description: "Fill the open operator form without saving. Only fields shown in get_operator_form_draft are editable.",
                                 inputs: CommandField.structure([locationField] + fieldDefinitions), outputSchema: result) { [self] args in
            let (location, current) = try lookup(args)
            var draft = current
            for (key, value) in args where key != "location" {
                guard draft.values[key] != nil else { throw StudioError("The form has no editable field named \(key).") }
                if key == "scheduled_date", ServiceSchedule.date(value as? String ?? "") == nil { throw StudioError("Choose a date in YYYY-MM-DD format.") }
                draft.values[key] = value
            }
            draft.issue = nil
            drafts[location] = draft
            return state(draft, location)
        }
        store.registerNativeTool(name: "submit_operator_form", description: "Save the active operator form and return to its workspace, as pressing Save would.",
                                 inputs: CommandField.structure([locationField]), outputSchema: PresentationCommands.ack) { [weak store] args in
            let (location, draft) = try lookup(args)
            do {
                guard draft.saveEnabled(at: location) else { throw StudioError("Enter a title before saving.") }
                guard let store, draft.serviceID == store.service.id else { throw StudioError("The current service changed. Reopen the form.") }
                var values = draft.values.merging(draft.target) { _, value in value }
                if let scheduled = values.removeValue(forKey: "scheduled") as? Bool, !scheduled {
                    values.removeValue(forKey: "scheduled_date")
                    if draft.command == "rename_service" { values["unschedule"] = true }
                }
                try store.perform(draft.command, values)
                if location == .sidebar { try store.perform("set_service_sidebar", ["tab": "service"]) }
                else { try store.perform("open_workspace_view", ["view": draft.returnView.rawValue]) }
            } catch {
                self.setIssue(error.localizedDescription, at: location)
                throw error
            }
            return ["ok": true]
        }
    }
}
