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
        OperatorInterface.windows.add(window)
        defer { window.orderOut(nil) }
        let store = ScreensSession.configured(StudioStore(storageURL: nil))
        // Bibles come from Screens Cloud, so the Scripture reads use two chapters of the King James Version in its format.
        try Bibles.openForChecks(JSONDecoder().decode(BibleFileContents.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Scripture/psalm-23-and-john-3.json"))))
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
        // A ProPresenter presentation with one empty slide.
        let presentation = FileManager.default.temporaryDirectory.appendingPathComponent("screens-audit.pro")
        try Data([0x6A, 0x14, 0x0A, 0x03, 0x0A, 0x01, 0x41, 0x52, 0x0B, 0x30, 0x01, 0x48, 0x0B, 0xBA, 0x01, 0x04, 0x12, 0x02, 0x0A, 0x00, 0x60, 0x01]).write(to: presentation)
        let values: JSONRecord = ["path": presentation.path, "item_id": item.id, "slide_id": slide.id, "object_id": object.id, "object_ids": [object.id],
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
                if name == "get_editor_object_geometry" || name == "export_object_clip" { args["slide_id"] = slide.id }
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
        try await verifyPromptsAndPermissions(store: store, call: call)
        try await verifyTimelineCommands(store: store, call: call)
        try await verifyTimecode(store: store, call: call)
        try await verifySlideHotKeys(store: store, call: call)
        try verifyPlanningCenterSequences(store: store)
        try await verifyKeyMappings(store: store, call: call)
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

extension OperatorCoverageChecks {
    /// The prompts over the slides, the small pages that were once only clickable, and permissions, which a command can
    /// read and ask for but never grant.
    @MainActor static func verifyPromptsAndPermissions(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        func refused(_ name: String, _ args: JSONRecord) async -> Bool { do { _ = try await call(name, args); return false } catch { return true } }
        let item = store.selectedItem!, slide = store.selectedSlide!
        _ = try await call("open_workspace_prompt", ["kind": "slide_timing", "slide_id": slide.id])
        guard try await call("set_workspace_prompt", ["text": "0"])["ready"] as? Bool == false, await refused("finish_workspace_prompt", ["save": true]) else { throw StudioError("The timing prompt took a time of 0.") }
        _ = try await call("set_workspace_prompt", ["text": "7.5"])
        guard try await call("finish_workspace_prompt", ["save": true])["open"] as? Bool == false,
              store.service.items.flatMap(\.slides).first(where: { $0.id == slide.id })?.autoAdvanceSeconds == 7.5 else { throw StudioError("The timing prompt did not set the slide's time.") }
        _ = try await call("set_slide_auto_advance", ["slide_id": slide.id, "seconds": slide.autoAdvanceSeconds ?? 0])

        _ = try await call("start_section", ["slide_id": slide.id, "section": "Verse 1"])
        let named = try await call("open_workspace_prompt", ["kind": "new_arrangement", "item_id": item.id])
        guard named["text"] as? String == "New arrangement" else { throw StudioError("The arrangement prompt did not suggest a name.") }
        _ = try await call("set_song_tools", ["arrangement_name": "Acoustic"])
        _ = try await call("finish_workspace_prompt", ["save": true])
        guard let made = store.service.items.first(where: { $0.id == item.id })?.arrangements?.first(where: { $0.name == "Acoustic" }) else { throw StudioError("The arrangement prompt made nothing.") }
        _ = try await call("open_workspace_prompt", ["kind": "rename_arrangement", "item_id": item.id, "arrangement_id": made.id, "text": "Unplugged"])
        _ = try await call("finish_workspace_prompt", ["save": false])
        guard store.service.items.first(where: { $0.id == item.id })?.arrangements?.first(where: { $0.id == made.id })?.name == "Acoustic" else { throw StudioError("Cancel renamed the arrangement.") }
        for _ in 0..<4 { _ = try await call("undo", [:]) }

        guard try await call("set_ai_page", ["tab": "pictures"])["ai_tab"] as? String == "pictures",
              try await call("show_service_times", ["visible": true])["service_times_place"] as? String == "timers",
              try await call("show_service_times", ["visible": false])["service_times_open"] as? Bool == false,
              try await call("show_overlay_starts", ["visible": true])["overlay_starts_open"] as? Bool == true,
              try await call("show_overlay_starts", ["visible": false])["overlay_starts_open"] as? Bool == false else { throw StudioError("A page did not follow its command.") }
        _ = try await call("set_ai_page", ["tab": "assistant"])

        let permissions = try await call("get_permissions", [:])["permissions"] as? [JSONRecord] ?? []
        guard Set(permissions.compactMap { $0["kind"] as? String }) == Set(SystemPermission.allCases.map(\.rawValue)) else { throw StudioError("get_permissions left one out.") }
        guard await refused("request_permission", ["kind": "everything"]), await refused("close_file_chooser", [:]), await refused("answer_quit_prompt", ["quit": true]),
              await refused("open_file_chooser", ["purpose": "moved_video", "media_id": "missing"]), await refused("show_media_in_finder", ["path": "/no/such/file"]),
              await refused("set_app_window", ["window": "settings", "x": 10]) else { throw StudioError("A command ran with nothing to act on.") }
        for name in ["quit_screens", "answer_quit_prompt", "request_permission", "open_privacy_settings", "open_file_chooser"] where WorkspaceSync.remoteAllowed(name) {
            throw StudioError("Someone elsewhere could run \(name) on this Mac.")
        }
    }
}

extension OperatorCoverageChecks {
    /// Builds, moves and clears a timeline through the same commands the Timeline's controls run.
    /// Key Mappings: menu keys start from their defaults, a macro gets a key, unsafe, reserved and taken keys are
    /// refused, replace moves a key, reset puts it back, the page's filters narrow the list, and export and import
    /// carry the keys to another computer.
    @MainActor static func verifyKeyMappings(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        func mappings(_ args: JSONRecord = [:]) async throws -> [JSONRecord] { try await call("get_key_mappings", args)["mappings"] as? [JSONRecord] ?? [] }
        func entry(_ id: String) async throws -> JSONRecord? { try await mappings().first { $0["id"] as? String == id } }
        let start = try await call("get_key_mappings", [:])
        guard start["conflict_count"] as? Int == 0, try await entry("presentation.clear_all")?["key"] as? String == "F1",
              try await entry("view.show_mode")?["symbols"] as? String == "⇧⌘M" else { throw StudioError("Key Mappings did not start from the defaults: \(start["conflict_count"] ?? "")") }
        let macroID = try await call("create_macro", ["name": "Key test"])["macro_id"] as? String ?? ""
        let id = "macro.\(macroID)"
        for refused in ["G", "Command-Q", "Command-Shift-M"] {
            var failed = false
            do { _ = try await call("set_key_mapping", ["id": id, "key": refused]) } catch { failed = true }
            guard failed else { throw StudioError("\(refused) was accepted for a macro.") }
        }
        _ = try await call("set_key_mapping", ["id": id, "key": "Control-Option-7"])
        guard try await entry(id)?["key"] as? String == "Control-Option-7", KeyMappings.shared.key(for: id)?.symbols == "⌃⌥7" else { throw StudioError("The macro's key was not saved.") }
        _ = try await call("set_key_mapping", ["id": id, "key": "⇧⌘M", "replace": true])
        guard try await entry(id)?["key"] as? String == "Shift-Command-M", try await entry("view.show_mode")?["key"] == nil,
              KeyMappings.shared.shortcut("view.show_mode") == nil else { throw StudioError("Replace did not move Show Mode's key to the macro.") }
        _ = try await call("set_key_mapping", ["id": "view.show_mode", "reset": true])
        let clashing = try await call("get_key_mappings", ["conflicts": true])
        guard clashing["conflict_count"] as? Int == 2, (clashing["mappings"] as? [JSONRecord])?.count == 2 else { throw StudioError("A shared key was not listed under Conflicts.") }
        _ = try await call("set_key_mapping", ["id": id, "key": "F9"])
        let unused = try await mappings(["filter": "unused"]).map { $0["id"] as? String ?? "" }
        let show = try await mappings(["filter": "show", "query": "clear"]).map { $0["id"] as? String ?? "" }
        guard unused.contains("view.media_browser"), !unused.contains(id), show.contains("presentation.clear_all"), !show.contains("view.run") else {
            throw StudioError("The Unused and Show filters listed the wrong mappings.")
        }
        _ = try await call("set_key_mapping", ["id": "presentation.next_slide", "key": "Option-Shift-Right"])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("screens-key-mappings-\(UUID().uuidString).json").path
        guard try await call("export_key_mappings", ["path": path])["count"] as? Int == 2 else { throw StudioError("Export did not save both keys.") }
        _ = try await call("reset_key_mappings", [:])
        let afterReset = try await call("get_key_mappings", ["customized": true])
        guard afterReset["customized_count"] as? Int == 0 else {
            throw StudioError("Reset left changed keys: \((afterReset["mappings"] as? [JSONRecord] ?? []).map { "\($0["id"] ?? "") \($0["key"] ?? "none")" }).")
        }
        let imported = try await call("import_key_mappings", ["path": path])
        guard imported["imported"] as? Int == 2, try await entry("presentation.next_slide")?["key"] as? String == "Option-Shift-Right",
              try await entry(id)?["key"] as? String == "F9" else { throw StudioError("Import did not bring the keys back: \(imported).") }
        try? FileManager.default.removeItem(atPath: path)
        let page = try await call("set_key_mappings_page", ["filter": "menu", "query": "clear", "recording_id": id])["key_mappings_page"] as? JSONRecord
        guard page?["filter"] as? String == "menu", page?["recording_id"] as? String == id else { throw StudioError("The Key Mappings page did not follow its command.") }
        _ = try await call("set_key_mappings_page", ["filter": "all", "query": "", "recording_id": ""])
        _ = try await call("reset_key_mappings", [:])
        _ = try await call("delete_macro", ["macro_id": macroID])

        // A section's key is Control with a letter or digit, or a letter pressed alone in Run.
        func chorus() async throws -> JSONRecord? {
            (try await call("get_sections_and_labels", [:])["sections"] as? [JSONRecord])?.first { $0["section_id"] as? String == "section-chorus" }
        }
        guard try await chorus()?["key"] as? String == "Control-C", try await entry("section.section-chorus")?["key"] as? String == "Control-C" else {
            throw StudioError("Chorus did not start on Control-C.")
        }
        _ = try await call("set_key_mapping", ["id": "section.section-chorus", "key": "Q"])
        guard try await chorus()?["hot_key_style"] as? String == "plain", try await chorus()?["key"] as? String == "Q",
              try await entry("section.section-chorus")?["symbols"] as? String == "Q" else { throw StudioError("A plain letter was not saved as the section's key.") }
        for refused in ["Shift-Q", "Command-Q", "7"] {
            var failed = false
            do { _ = try await call("set_key_mapping", ["id": "section.section-chorus", "key": refused]) } catch { failed = true }
            guard failed else { throw StudioError("\(refused) was accepted for a section.") }
        }
        // No slide has Q, so pressing it goes to the section rather than reporting no slide.
        var pressed: JSONRecord?
        var pressError = ""
        do { pressed = try await call("press_slide_hot_key", ["key": "Q"]) } catch { pressError = error.localizedDescription }
        guard pressed?["section"] as? String == "Chorus" || (pressed == nil && !pressError.contains("no section has the hot key")) else {
            throw StudioError("Pressing Q did not go to Chorus: \(pressed ?? [:]) \(pressError)")
        }
        _ = try await call("update_saved_section", ["section_id": "section-chorus", "hot_key": "7", "hot_key_style": "control"])
        var digitAlone = false
        do { _ = try await call("update_saved_section", ["section_id": "section-chorus", "hot_key_style": "plain"]) } catch { digitAlone = true }
        guard digitAlone, try await chorus()?["key"] as? String == "Control-7" else { throw StudioError("A digit was allowed alone.") }
        _ = try await call("update_saved_section", ["section_id": "section-chorus", "hot_key": "c", "hot_key_style": "control"])
        guard try await chorus()?["key"] as? String == "Control-C" else { throw StudioError("Chorus did not go back to Control-C.") }
        print("Verified Key Mappings defaults, macro keys, refused and replaced keys, conflicts, filters, reset, export, import and section keys pressed alone or with Control through MCP.")
    }

    /// Planning Center's song order matches sections by meaning (V1, Verse, Chorus 1, PC, Chorus x2), prefers the
    /// order changed for one plan, reports labels that match nothing, and becomes the chosen arrangement.
    @MainActor static func verifyPlanningCenterSequences(store: StudioStore) throws {
        let sections = ["Verse 1", "Verse 2", "Chorus", "Pre-Chorus", "Bridge"]
        let (order, unmatched) = PlanningCenterSequence.order(["V1", "PC", "Chorus 1", "Verse 2", "C x2", "B", "Tag", "Verse"], sections: sections)
        guard order == [0, 3, 2, 1, 2, 2, 4, 0], unmatched == ["Tag"] else { throw StudioError("Planning Center labels matched wrongly: \(order) \(unmatched).") }
        let plan = PlanningCenterSequence.labels(item: ["custom_arrangement_sequence": ["Chorus", "Verse 1"]], arrangement: ["sequence": ["Verse 1", "Chorus"]])
        let saved = PlanningCenterSequence.labels(item: ["custom_arrangement_sequence": [String]()], arrangement: ["sequence_short": ["V1", "C"]])
        guard plan.labels == ["Chorus", "Verse 1"], plan.customized, saved.labels == ["V1", "C"], !saved.customized else {
            throw StudioError("The plan's own song order did not win over the arrangement's.")
        }
        guard var song = store.service.items.first else { throw StudioError("No presentation to arrange.") }
        song.sections = [SongSection(name: "Verse 1", color: "#3B82F6"), SongSection(name: "Chorus", color: "#EF4444")]
        let names = (song.sections ?? []).map(\.name)
        let first = song.applyPlanningSequence([names[1], names[0], names[1], "Nothing 9"], name: "Sunday")
        let again = song.applyPlanningSequence([names[0]], name: "Sunday")
        guard first.applied, first.unmatched == ["Nothing 9"], again.applied, song.arrangements?.filter({ $0.name == "Sunday" }).count == 1,
              song.chosenArrangement?.sectionIDs == [song.sections![0].id] else { throw StudioError("Planning Center's order did not become the chosen arrangement.") }
        print("Verified matching Planning Center song orders to sections, the plan's own order winning, and the arrangement it makes.")
    }

    /// A slide's hot key is saved, refused when another slide has it unless replaced, pressed to show the slide, and
    /// chosen in the Hot key… popover through the same commands.
    @MainActor static func verifySlideHotKeys(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let item = store.service.items.first { $0.slides.filter { !$0.isDisabled }.count >= 2 }!
        let first = item.slides.filter { !$0.isDisabled }[0], second = item.slides.filter { !$0.isDisabled }[1]
        _ = try await call("select_slide", ["slide_id": first.id])
        _ = try await call("edit_slide", ["slide_id": first.id, "hot_key": "g"])
        var refused = false
        do { _ = try await call("edit_slide", ["slide_id": second.id, "hot_key": "G"]) } catch { refused = true }
        var badLetter = false
        do { _ = try await call("edit_slide", ["slide_id": second.id, "hot_key": "7"]) } catch { badLetter = true }
        guard refused, badLetter, store.service.items.first(where: { $0.id == item.id })?.slide(withHotKey: "G")?.id == first.id else {
            throw StudioError("A taken or invalid hot key was accepted.")
        }
        let opened = try await call("set_slide_hot_key_editor", ["slide_id": second.id])["slide_hot_key_editor"] as? JSONRecord
        let chosen = try await call("set_slide_hot_key_editor", ["slide_id": second.id, "key": "g"])["slide_hot_key_editor"] as? JSONRecord
        guard opened?["key"] as? String == "", chosen?["key"] as? String == "G" else { throw StudioError("The Hot key… popover did not follow its command.") }
        _ = try await call("edit_slide", ["slide_id": second.id, "hot_key": "G", "replace": true])
        _ = try await call("set_slide_hot_key_editor", ["slide_id": ""])
        let moved = store.service.items.first { $0.id == item.id }!
        guard moved.slide(withHotKey: "G")?.id == second.id, moved.slides.first(where: { $0.id == first.id })?.hotKey == nil else {
            throw StudioError("Replacing a hot key did not move it.")
        }
        let service = try await call("get_service", [:])["service"] as? JSONRecord
        let slides = ((service?["items"] as? [JSONRecord])?.first { $0["id"] as? String == item.id }?["slides"] as? [JSONRecord]) ?? []
        guard slides.contains(where: { $0["id"] as? String == second.id && $0["hotKey"] as? String == "G" }) else { throw StudioError("get_service did not show the hot key.") }
        let pressed = try await call("press_slide_hot_key", ["key": "g"])
        guard pressed["slide_id"] as? String == second.id, pressed["shown"] as? Bool == true,
              store.session.servicePlayback?.slideID == second.id else { throw StudioError("Pressing a hot key did not show its slide: \(pressed).") }
        var missing = false
        do { _ = try await call("press_slide_hot_key", ["key": "Q"]) } catch { missing = true }
        guard missing else { throw StudioError("A hot key no slide has was accepted.") }
        _ = try await call("edit_slide", ["slide_id": second.id, "hot_key": ""])
        guard store.service.items.first(where: { $0.id == item.id })?.slides.allSatisfy({ $0.hotKey == nil }) == true else { throw StudioError("Clearing the hot key left it.") }
        print("Verified setting, refusing, replacing, reading, pressing and clearing slide hot keys through MCP.")
    }

    /// LTC written into sound and MIDI Time Code are read back exactly, and incoming timecode plays the timeline that
    /// follows it from the right moment, through the same commands the Timecode settings and the Timeline use.
    @MainActor static func verifyTimecode(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        // Typed timecode.
        guard Timecode.seconds(from: "01:00:00:15", frames: 30) == 3600.5, Timecode.seconds(from: "-00:00:01:15", frames: 30) == -1.5,
              Timecode.seconds(from: "1:30", frames: 30) == 90, Timecode.seconds(from: "1:2:3:4:5", frames: 30) == nil,
              Timecode.seconds(from: "00:00:00:30", frames: 30) == nil, Timecode.text(seconds: 3600.5, frames: 30) == "01:00:00:15",
              Timecode.text(seconds: -1.6, frames: 25) == "-00:00:01:15" else { throw StudioError("Typed timecode was read or written wrongly.") }

        // LTC at 30 and 25 frames a second, with silence before it and a weak signal.
        for fps in [30, 25] {
            let codes = (0..<fps + 6).map { Timecode(hours: 1, minutes: 2, seconds: 3 + $0 / fps, frames: $0 % fps) }
            var decoder = LTCDecoder(sampleRate: 48_000)
            let samples = [Float](repeating: 0, count: 4_000) + ltcSamples(codes, fps: fps, level: 0.05)
            var heard: [Timecode] = []
            for start in stride(from: 0, to: samples.count, by: 512) {
                let chunk = Array(samples[start..<min(samples.count, start + 512)])
                chunk.withUnsafeBufferPointer { heard += decoder.process($0) }
            }
            guard heard.count >= codes.count - 2, Array(codes[1..<(heard.count + 1)]) == heard, decoder.frameCount == fps else {
                throw StudioError("LTC at \(fps) fps was heard as \(heard.map(\.text).prefix(4)) (\(heard.count) of \(codes.count)) at \(decoder.frameCount ?? 0) fps.")
            }
        }

        // MIDI Time Code quarter frames and a full frame.
        var assembler = MTCAssembler()
        let target = Timecode(hours: 1, minutes: 2, seconds: 3, frames: 4)
        let found = mtcQuarterFrames(target, rate: 3).compactMap { assembler.add($0) }
        guard found.count == 1, found[0].0 == target, found[0].1 == 30,
              let full = MTCAssembler.fullFrame([0xF0, 0x7F, 0x7F, 0x01, 0x01, 0x21, 0x02, 0x03, 0x04, 0xF7]),
              full.0 == Timecode(hours: 1, minutes: 2, seconds: 3, frames: 4), full.1 == 25 else { throw StudioError("MIDI Time Code was read wrongly.") }

        // Settings, and a timeline that follows timecode from one hour.
        let item = store.selectedItem!
        let before = item.timing, setupBefore = store.showSetup.inputs.timecode
        let settings = try await call("set_timecode_settings", ["enabled": true, "source": "midi", "format": "30", "offset": -1])["timecode"] as? JSONRecord
        guard settings?["offset_text"] as? String == "-00:00:01:00" else { throw StudioError("set_timecode_settings did not save the offset.") }
        _ = try await call("set_timeline", ["item_id": item.id, "timecode": true, "timecode_start": 3600, "duration": 120])
        let timeline = try await call("get_timeline", ["item_id": item.id])
        guard timeline["timecode"] as? Bool == true, timeline["timecode_start_text"] as? String == "01:00:00:00" else { throw StudioError("get_timeline did not show timecode.") }
        TimecodeInput.shared.apply(store.showSetup.inputs.timecode)

        // 01:00:11:00 arrives; with the offset of a second it plays the timeline ten seconds in.
        for byte in mtcQuarterFrames(Timecode(hours: 1, minutes: 0, seconds: 11, frames: 0), rate: 3) {
            TimecodeInput.shared.midiQuarterFrame(byte, from: "Rig")
        }
        let status = try await call("get_timecode", [:])
        let player = TimelinePlayer.shared
        guard status["state"] as? String == "playing", status["timecode"] as? String == "01:00:11:00",
              status["following_item_id"] as? String == item.id, player.playing, player.itemID == item.id,
              abs(player.position - (10 + 2.0 / 30)) < 0.05,
              try await call("get_timeline", ["item_id": item.id])["following_timecode"] as? Bool == true else {
            throw StudioError("Timecode did not play the timeline: \(status), position \(player.position).")
        }

        // Stopped by the operator, it stays stopped while timecode carries on; timecode leaving it lets go.
        _ = try await call("stop_timeline", [:])
        for byte in mtcQuarterFrames(Timecode(hours: 1, minutes: 0, seconds: 12, frames: 0), rate: 3) { TimecodeInput.shared.midiQuarterFrame(byte, from: "Rig") }
        guard !player.playing else { throw StudioError("Timecode restarted a timeline the operator stopped.") }
        for byte in mtcQuarterFrames(Timecode(hours: 2, minutes: 0, seconds: 0, frames: 0), rate: 3) { TimecodeInput.shared.midiQuarterFrame(byte, from: "Rig") }
        for byte in mtcQuarterFrames(Timecode(hours: 1, minutes: 0, seconds: 31, frames: 0), rate: 3) { TimecodeInput.shared.midiQuarterFrame(byte, from: "Rig") }
        guard player.playing, abs(player.position - (30 + 2.0 / 30)) < 0.05 else { throw StudioError("Timecode did not pick the timeline up again.") }

        // Another MIDI source is ignored; turning timecode off stops the timeline.
        _ = try await call("set_timecode_settings", ["midi_source": "Other"])
        TimecodeInput.shared.apply(store.showSetup.inputs.timecode)
        for byte in mtcQuarterFrames(Timecode(hours: 1, minutes: 0, seconds: 50, frames: 0), rate: 3) { TimecodeInput.shared.midiQuarterFrame(byte, from: "Rig") }
        guard abs(player.position - (30 + 2.0 / 30)) < 0.5 else { throw StudioError("Timecode from another MIDI source was followed.") }
        _ = try await call("set_timecode_settings", ["enabled": false])
        TimecodeInput.shared.apply(store.showSetup.inputs.timecode)
        guard !player.playing, try await call("get_timecode", [:])["state"] as? String == "not_engaged" else { throw StudioError("Turning timecode off did not stop it.") }

        _ = try await call("set_timeline", ["item_id": item.id, "timecode": false, "timecode_start": 0, "duration": 0])
        _ = try await call("rewind_timeline", ["item_id": item.id])
        _ = try await call("set_timecode_settings", ["source": "audio", "midi_source": "", "format": "auto", "offset": 0])
        guard store.service.items.first(where: { $0.id == item.id })?.timing == before, store.showSetup.inputs.timecode == setupBefore else {
            throw StudioError("Turning timecode off left settings behind.")
        }
        print("Verified LTC and MIDI Time Code decoding, typed timecode, and timecode playing, holding and releasing a timeline through MCP.")
    }

    /// LTC for these frames as a square wave at 48 kHz, in biphase mark code.
    static func ltcSamples(_ codes: [Timecode], fps: Int, level: Float) -> [Float] {
        var samples: [Float] = []
        var sign: Float = 1
        let half = 48_000 / Double(fps * 80) / 2
        var clock = 0.0
        for code in codes {
            var bits = [UInt8](repeating: 0, count: 80)
            func put(_ value: Int, _ start: Int, _ count: Int) { for bit in 0..<count { bits[start + bit] = UInt8((value >> bit) & 1) } }
            put(code.frames % 10, 0, 4); put(code.frames / 10, 8, 2)
            put(code.seconds % 10, 16, 4); put(code.seconds / 10, 24, 3)
            put(code.minutes % 10, 32, 4); put(code.minutes / 10, 40, 3)
            put(code.hours % 10, 48, 4); put(code.hours / 10, 56, 2)
            for (index, bit) in LTCDecoder.syncWord.enumerated() { bits[64 + index] = bit }
            for bit in bits {
                sign = -sign
                clock += half
                while Double(samples.count) < clock { samples.append(sign * level) }
                if bit == 1 { sign = -sign }
                clock += half
                while Double(samples.count) < clock { samples.append(sign * level) }
            }
        }
        return samples
    }

    /// The eight MIDI Time Code quarter frames for a moment, at rate 0 (24), 1 (25), 2 (29.97 drop) or 3 (30).
    static func mtcQuarterFrames(_ code: Timecode, rate: Int) -> [UInt8] {
        let values = [code.frames & 0xF, code.frames >> 4 & 1, code.seconds & 0xF, code.seconds >> 4 & 3,
                      code.minutes & 0xF, code.minutes >> 4 & 3, code.hours & 0xF, code.hours >> 4 & 1 | rate << 1]
        return values.enumerated().map { UInt8($0.offset << 4 | $0.element) }
    }

    @MainActor static func verifyTimelineCommands(store: StudioStore, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let item = store.selectedItem!, slide = store.selectedSlide!
        let before = item.timing
        let slideCue = try await call("add_timeline_cue", ["item_id": item.id, "track": "slides", "time": 4, "slide_id": slide.id])["cue_id"] as! String
        let actionCue = try await call("add_timeline_cue", ["item_id": item.id, "track": "actions", "time": 2, "action": ["command": "hide_message"] as JSONRecord])["cue_id"] as! String
        _ = try await call("update_timeline_cue", ["item_id": item.id, "cue_id": slideCue, "time": 7])
        _ = try await call("nudge_timeline_cues", ["item_id": item.id, "seconds": 1, "cue_ids": [slideCue]])
        _ = try await call("set_timeline", ["item_id": item.id, "duration": 60, "loop": true])
        let read = try await call("get_timeline", ["item_id": item.id])
        guard let slides = read["slide_cues"] as? [JSONRecord], slides.count == 1, slides[0]["name"] as? String == "Cue 1",
              slides[0]["time"] as? Double == 8, (read["action_cues"] as? [JSONRecord])?.count == 1,
              read["duration"] as? Double == 60, read["loop"] as? Bool == true else { throw StudioError("Timeline cues did not match: \(read)") }
        var refused = false
        do { _ = try await call("add_timeline_cue", ["item_id": item.id, "track": "slides", "time": 90, "slide_id": slide.id]) } catch { refused = true }
        guard refused else { throw StudioError("A cue after the end of the timeline was accepted.") }
        guard try await call("set_timeline_view", ["selected_cue_id": actionCue])["selected_cue_id"] as? String == actionCue else { throw StudioError("Cue was not selected.") }
        guard try await call("set_timeline_playhead", ["item_id": item.id, "time": 3])["position"] as? Double == 3,
              try await call("rewind_timeline", ["item_id": item.id])["position"] as? Double == 0 else { throw StudioError("The playhead did not move.") }
        _ = try await call("set_timeline_slide_cues", ["item_id": item.id, "cues": [["cue_id": slideCue, "slide_id": slide.id, "time": 5] as JSONRecord]])
        guard (try await call("get_timeline", ["item_id": item.id])["slide_cues"] as? [JSONRecord])?.first?["time"] as? Double == 5 else { throw StudioError("The Slides track was not replaced.") }
        _ = try await call("remove_timeline_cues", ["item_id": item.id, "cue_ids": [slideCue, actionCue]])
        _ = try await call("set_timeline", ["item_id": item.id, "duration": 0, "loop": false])
        _ = try await call("set_timeline_view", ["selected_cue_id": ""])
        guard store.service.items.first(where: { $0.id == item.id })?.timing == before else { throw StudioError("Clearing the timeline left cues behind.") }
        print("Verified adding, moving, reading, refusing, selecting and removing timeline cues, and moving the playhead, through MCP.")
    }
}
