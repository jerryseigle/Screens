import SwiftUI

/// The rows, selection and loading state the operator sees in the service sidebar.
@MainActor
final class ServiceBrowserState: ObservableObject {
    static let shared = ServiceBrowserState()
    @Published private(set) var opening = false
    @Published private(set) var refreshing = false
    @Published private(set) var calendarIssue: String?

    func matches(_ text: String) -> Bool {
        let query = DeskNavigation.shared.libraryQuery
        return query.isEmpty || text.localizedCaseInsensitiveContains(query)
    }

    func neighbors(of id: String, in plans: [ScheduledService]) -> (previous: String?, next: String?) {
        let current = plans.firstIndex { $0.id == id } ?? 0
        return (current > 0 ? plans[current - 1].id : nil,
                plans.indices.contains(current + 1) ? plans[current + 1].id : nil)
    }

    func register(in store: StudioStore) {
        let row = CommandField.structure([
            CommandField("id", "string", "Service ID, saved library ID or service item ID."),
            CommandField("title", "string", "Name shown in the library."),
            CommandField("type", "string", "Type of row.", choices: ["service", "saved_presentation", "service_item"]),
            CommandField("source", "string", "Planning provider or service name."),
            CommandField("source_service_id", "string", "Source service for a presentation.", required: false),
            CommandField("kind", "string", "Presentation type shown by the row's icon.", required: false, choices: ItemKind.allCases.map(\.rawValue)),
            CommandField("date", "string", "Scheduled day, when supplied.", required: false),
            CommandField("slide_count", "integer", "Number of slides in this presentation.", required: false)
        ])
        let schema = CommandField.structure([
            CommandField("rows", "array", "Rows in the selected library scope after filtering.", items: row),
            CommandField("active_service_id", "string", "Current service."),
            CommandField("opening", "boolean", "Navigating to another service."),
            CommandField("previous_service_id", "string", "Destination of the previous-service arrow when available.", required: false),
            CommandField("next_service_id", "string", "Destination of the next-service arrow when available.", required: false),
            CommandField("can_refresh", "boolean", "The connected calendar can be refreshed."),
            CommandField("refreshing", "boolean", "Refreshing the provider schedule."),
            CommandField("issue", "string", "Latest sidebar navigation or schedule error, when present.", required: false)
        ])
        func state(in store: StudioStore) -> JSONRecord {
            var rows: [JSONRecord] = []
            let plans = PlanningCenterConnection.shared.serviceChoices(store.scheduledServices)
            if DeskNavigation.shared.libraryScope == "services" {
                rows = plans.filter { matches($0.title) }.map { plan in
                    var row: JSONRecord = ["id": plan.id, "title": plan.title, "type": "service", "source": plan.source]
                    if let day = plan.day { row["date"] = day }
                    return row
                }
            } else {
                rows = store.savedPresentations.filter { matches($0.item.title) }.map { entry in
                    ["id": entry.id, "type": "saved_presentation", "title": entry.item.title, "source": "Saved items",
                     "source_service_id": entry.sourceServiceID, "kind": entry.item.kind.rawValue, "slide_count": entry.item.slides.count]
                }
                for plan in store.scheduledServices {
                    rows += plan.items.filter { matches($0.title) }.map { item in
                        ["id": item.id, "type": "service_item", "title": item.title, "source": plan.title,
                         "source_service_id": plan.id, "kind": item.kind.rawValue, "slide_count": item.slides.count]
                    }
                }
            }
            var result: JSONRecord = ["rows": rows, "active_service_id": store.service.id, "opening": opening, "refreshing": refreshing,
                                      "can_refresh": PlanningCenterConnection.shared.connected && !refreshing]
            if !opening {
                let adjacent = neighbors(of: store.service.id, in: plans)
                result["previous_service_id"] = adjacent.previous
                result["next_service_id"] = adjacent.next
            }
            if let calendarIssue { result["issue"] = calendarIssue }
            return result
        }
        store.registerNativeTool(name: "get_service_browser", description: "Read the filtered service library rows in the operator’s current order, active service and schedule progress. Set the scope or query with set_service_sidebar.",
                                 inputs: CommandField.structure([]), outputSchema: schema, readOnly: true) { [weak store] _ in
            guard let store else { throw StudioError("Open Screens first.") }
            return state(in: store)
        }
        store.registerNativeAsyncTool(name: "open_sidebar_service", description: "Open an adjacent scheduled service using the sidebar arrows, or choose a specific local or connected service. Returns to the service order.",
                                      inputs: CommandField.structure([CommandField("direction", "string", "Direction in displayed schedule.", required: false, choices: ["previous", "next"]),
                                                                      CommandField("service_id", "string", "Specific scheduled service ID, instead of a direction.", required: false)]),
                                      outputSchema: schema) { [weak store, self] args in
            guard let store, !opening else { throw StudioError("Wait for the current service to finish opening.") }
            let plans = PlanningCenterConnection.shared.serviceChoices(store.scheduledServices)
            let id: String
            if let direction = args["direction"] as? String {
                guard args["service_id"] == nil else { throw StudioError("Choose a direction or a service ID.") }
                let adjacent = neighbors(of: store.service.id, in: plans)
                guard let destination = (direction == "next" ? adjacent.next : adjacent.previous) else { throw StudioError("There is no service in that direction.") }
                id = destination
            } else if let selected = args["service_id"] as? String, plans.contains(where: { $0.id == selected }) { id = selected }
            else { throw StudioError("Choose an existing service or a direction.") }
            opening = true
            calendarIssue = nil
            do {
                try await store.performAsync("open_scheduled_service", ["service_id": id])
                try store.perform("set_service_sidebar", ["tab": "service"])
                opening = false
                return state(in: store)
            } catch {
                opening = false
                calendarIssue = error.localizedDescription
                _ = try? store.perform("set_service_sidebar", ["tab": "service"])
                throw error
            }
        }
        store.registerNativeAsyncTool(name: "refresh_sidebar_calendar", description: "Refresh the connected service calendar shown in the sidebar and report the updated rows or provider error.",
                                      inputs: CommandField.structure([]), outputSchema: schema) { [weak store, self] _ in
            guard let store, !refreshing else { throw StudioError("The service calendar is already refreshing.") }
            refreshing = true
            calendarIssue = nil
            do {
                try await store.performAsync("refresh_planning_schedule")
                refreshing = false
                return state(in: store)
            } catch {
                refreshing = false
                if !Task.isCancelled { calendarIssue = error.localizedDescription }
                throw error
            }
        }
    }
}
