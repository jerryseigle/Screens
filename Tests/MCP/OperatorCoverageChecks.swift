import AppKit
@testable import Screens

/// Exercise the same runtime registrations a chatbot receives. Supply --screens-ui-test and the app resources.
/// Build alongside PlanningCenterChecks with -D SCREENS_COVERAGE_CHECK for its offline provider.
@main
struct OperatorCoverageChecks {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Use isolated preferences.") }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 900, height: 620),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.title = "SCREENS"
        window.orderBack(nil)
        OperatorInterface.record(.wide, for: window)
        defer { window.orderOut(nil) }
        let store = ScreensSession.configured(StudioStore(storageURL: nil))
        let client = AssistantSession(store: store)
        func request(_ method: String, _ fields: JSONRecord = [:]) async throws -> JSONRecord {
            var params = fields
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                               "io.modelcontextprotocol/clientCapabilities": [:]] as JSONRecord
            let body: JSONRecord = ["id": 1, "jsonrpc": "2.0", "method": method, "params": params]
            let bytes = try JSONSerialization.data(withJSONObject: body)
            guard let reply = await client.response(to: bytes),
                  let message = try JSONSerialization.jsonObject(with: reply) as? JSONRecord,
                  let result = message["result"] as? JSONRecord else { throw StudioError("MCP rejected \(method) at dispatch.") }
            return result
        }
        func call(_ name: String, _ params: JSONRecord = [:]) async throws -> JSONRecord {
            let reply = try await request("tools/call", ["name": name, "arguments": params])
            guard let result = reply["structuredContent"] as? JSONRecord else {
                throw StudioError("\(name): \(reply["content"] ?? "no response")")
            }
            return result
        }
        guard let tools = try await request("tools/list")["tools"] as? [JSONRecord] else { throw StudioError("Missing tool list.") }
        let names = tools.compactMap { $0["name"] as? String }
        guard Set(names).count == tools.count else { throw StudioError("Missing or duplicated tool name.") }
        for (name, tool) in zip(names, tools) {
            guard let annotation = tool["annotations"] as? JSONRecord, annotation["readOnlyHint"] is Bool,
                  tool["inputSchema"] is JSONRecord, tool["outputSchema"] is JSONRecord else {
                throw StudioError("Incomplete registration for \(name).")
            }
            let rejected = try await request("tools/call", ["name": name, "arguments": ["__unknown_input": true]])
            let detail = (rejected["content"] as? [JSONRecord])?.first?["text"] as? String ?? ""
            guard rejected["isError"] as? Bool == true,
                  detail.contains("Unknown input") || detail.contains("Missing required input") else {
                throw StudioError("\(name) did not reject the input at its schema boundary: \(detail)")
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlanningFixture.self]
        let fixture = URLSession(configuration: config)
        defer { fixture.invalidateAndCancel() }
        _ = try await PlanningCenterConnection.shared.connect(PlanningCenterClient(applicationID: "fixture", secret: "offline", session: fixture), using: store)
        _ = try await call("refresh_planning_schedule")

        let item = store.selectedItem!, slide = store.selectedSlide!, object = slide.objects.first!
        let image = try await call("import_media", ["name": "Audit PNG", "mime_type": "image/png",
            "data": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="])
        let timer = try await call("create_timer", ["name": "Audit countdown"])
        let folder = try await call("add_media_folder", ["path": FileManager.default.temporaryDirectory.path, "name": "Audit folder"])
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("screens-audit-notes.txt")
        try "Audit sermon notes.\n\nSecond point.".write(to: notes, atomically: true, encoding: .utf8)
        let values: JSONRecord = ["item_id": item.id, "slide_id": slide.id, "object_id": object.id,
                                  "timer_id": timer["timer_id"]!, "folder_id": folder["folder_id"]!, "chords": "[G]Amazing [C]grace", "from_key": "G", "to_key": "A", "source": notes.path,
                                  "theme_id": store.presentationThemes[0].id, "media_id": image["media_id"]!,
                                  "output_id": store.outputs[0].id, "target_id": slide.id, "scope": "slide", "channel": "slide",
                                  "location": "sidebar", "service_type_id": "42", "plan_id": "10",
                                  "reference": "John 3:16", "query": "shepherd", "text": "Audit hymn\n\nVerse 1\nLine one"]
        var reads = 0
        var failures: [String] = []
        for tool in tools {
            guard let metadata = tool["annotations"] as? JSONRecord, metadata["readOnlyHint"] as? Bool == true,
                  let name = tool["name"] as? String, let inputs = tool["inputSchema"] as? JSONRecord,
                  let output = tool["outputSchema"] as? JSONRecord else { continue }
            // Reads that need an outside account are checked for valid input only.
            if ["search_praisecharts"].contains(name) { continue }
            do {
                if name == "list_visible_transition_effects" { _ = try await call("open_transition_controls", ["scope": "toolbar", "channel": "slide"]) }
                if name == "get_live_draft" { _ = try await call("open_live_controls", ["channel": "message"]) }
                if name == "get_operator_form_draft" { _ = try await call("open_service_form", ["form": "new_service"]) }
                var args: JSONRecord = [:]
                for key in inputs["required"] as? [String] ?? [] {
                    guard let value = values[key] else { throw StudioError("Add a fixture for \(name).\(key).") }
                    args[key] = value
                }
                if name == "list_canvas_guides" { args["item_id"] = item.id }
                if name == "get_object_format" { args["object_id"] = object.id }
                if name == "get_editor_object_geometry" { args["slide_id"] = slide.id }
                let result = try await call(name, args)
                try CommandValidation.validate(result, schema: output, key: name)
                reads += 1
            } catch { failures.append("\(name): \(error.localizedDescription)") }
        }
        guard failures.isEmpty else { throw StudioError(failures.joined(separator: "\n")) }
        let choices = try await call("list_chat_apps", ["query": "TextEdit"])
        guard let textEdit = (choices["apps"] as? [JSONRecord])?.first,
              let path = textEdit["app_path"] as? String else { throw StudioError("Expected macOS TextEdit among installed apps.") }
        _ = try await call("set_chat_app", ["app_path": path])
        let ambiguous = try await request("tools/call", ["name": "set_chat_app", "arguments": ["app_path": path, "bundle_id": "com.apple.TextEdit"]])
        guard ambiguous["isError"] as? Bool == true,
              try await call("get_chat_app")["app_path"] as? String == path else { throw StudioError("Exact app selection or validation failed.") }
        try await verifyWorkspaceCommands(store: store, call: call)
        try await verifyServiceCommands(store: store, call: call)
        print("Verified MCP dispatch and invalid-input rejection for \(names.count) tools, successful structured results for \(reads) read-only tools, and exact chat-app selection.")
    }
}

extension OperatorCoverageChecks {
    @MainActor static func verifyServiceCommands(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let original = store.service
        let output = store.outputs
        let firstItem = original.items.first { !$0.slides.isEmpty }!
        let anchor = firstItem.slides[0]
        let slide = StudioSlide(label: "Service notes", theme: .ink, objects: [])
        let item = ServiceItem(title: "Fixture presentation", section: "Welcome", kind: .message, slides: [slide])
        let added = try await call("add_presentation", ["item": try StudioJSON.dictionary(item)])
        precondition(added["item_id"] as? String == item.id && store.service.items.contains(item))
        let selected = try await call("select_item", ["item_id": firstItem.id])
        precondition(selected["slide_id"] as? String == anchor.id && store.selectedSlide?.id == anchor.id)
        let placed = try await call("place_media", ["target": "append", "item_id": item.id,
                                                     "before_slide_id": slide.id, "assets": [["theme": "aurora"]]])
        let inserted = (placed["slide_ids"] as! [String])[0]
        precondition(store.service.items.first { $0.id == item.id }?.slides.map(\.id) == [inserted, slide.id])
        _ = try await call("relocate_slide", ["slide_id": inserted, "item_id": firstItem.id, "before_slide_id": anchor.id])
        precondition(store.selectedItem?.id == firstItem.id && store.selectedItem?.slides.first?.id == inserted)
        precondition(store.service.items.first { $0.id == item.id }?.slides == [slide])
        _ = try await call("delete_slide", ["slide_id": inserted])
        precondition(store.service.items.first { $0.id == firstItem.id }?.slides == firstItem.slides)

        let draft = try await call("export_service", [:])
        let opened = try await call("review_service_document", ["document": draft["document"]!])
        let review = try await call("get_file_operation", opened)
        precondition(review["status"] as? String == "review" && review["service_id"] as? String == original.id)
        _ = try await call("resolve_service_file", ["operation_id": opened["operation_id"]!, "accept": false])
        _ = try await call("set_service_sidebar", ["tab": "library", "scope": "services", "query": ""])
        let readsBeforeRefresh = PlanningFixture.requestCount
        let refreshed = try await call("refresh_sidebar_calendar", [:])
        let remoteID = PlanningCenterDraft.id(serviceType: "42", plan: "10")
        precondition(PlanningFixture.requestCount > readsBeforeRefresh && refreshed["refreshing"] as? Bool == false)
        precondition((refreshed["rows"] as! [JSONRecord]).contains { $0["id"] as? String == remoteID })
        let remote = try await call("open_sidebar_service", ["service_id": remoteID])
        precondition(remote["active_service_id"] as? String == remoteID && store.service.items.first?.title == "Hymn")
        let reopened = try await call("open_sidebar_service", ["service_id": original.id])
        precondition(reopened["active_service_id"] as? String == original.id && store.service.items.contains(item))
        precondition(store.outputs == output)
        print("Verified eight service, slide, media, file review and sidebar operations through MCP, with live outputs preserved.")
    }
}

extension OperatorCoverageChecks {
    @MainActor static func verifyWorkspaceCommands(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let item = store.selectedItem!, slide = store.selectedSlide!
        _ = try await call("copy_slide_to_clipboard", ["slide_id": slide.id])
        _ = try await call("paste_slide_from_clipboard", ["item_id": item.id, "after_slide_id": slide.id])
        guard let index = item.slides.firstIndex(of: slide),
              let slides = store.service.items.first(where: { $0.id == item.id })?.slides,
              slides.count == item.slides.count + 1, slides[index + 1].id != slide.id,
              slides[index + 1].objects.map(\.text) == slide.objects.map(\.text) else { throw StudioError("Slide clipboard mismatch.") }

        let pref = "show_transparency"
        let original = try await call("get_workspace_preferences", [:])[pref] as! Bool
        _ = try await call("set_workspace_preference", ["name": pref, "enabled": !original])
        guard try await call("get_workspace_preferences", [:])[pref] as? Bool == !original else { throw StudioError("Transparency did not change.") }
        _ = try await call("set_workspace_preference", ["name": pref, "enabled": original])

        ServiceFiles.shared.issue = "Fixture message"
        guard try await call("get_workspace_alert", [:])["message"] as? String == "Fixture message" else { throw StudioError("Missing alert.") }
        _ = try await call("dismiss_workspace_alert", [:])
        guard try await call("get_workspace_alert", [:])["message"] == nil else { throw StudioError("Alert stayed open.") }

        let about = try await call("show_about_window", ["visible": true, "section": "license"])
        guard about["section"] as? String == "license", let frame = about["frame"] as? JSONRecord,
              let x = frame["x"] as? Double, let y = frame["y"] as? Double else { throw StudioError("About window did not open.") }
        let moved = try await call("move_about_window", ["x": x + 4, "y": y])
        guard let origin = moved["frame"] as? JSONRecord, let current = try await call("get_about_window", [:])["frame"] as? JSONRecord,
              origin["x"] as? Double == current["x"] as? Double else { throw StudioError("Missing About window position.") }
        _ = try await call("show_about_window", ["visible": false])
        guard try await call("get_about_window", [:])["visible"] as? Bool == false else { throw StudioError("About window stayed open.") }
    }
}
