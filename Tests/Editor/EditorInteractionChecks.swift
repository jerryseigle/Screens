import Foundation
@testable import Screens

/// Link with the Mac debug app and run in a separate process. All changes use an in-memory service.
@main
struct EditorInteractionChecks {
    @MainActor static func main() async throws {
        let store = StudioStore(storageURL: nil)
        DeskNavigation.shared.register(in: store)
        let editor = EditorWorkspaceState()
        editor.register(in: store)
        let media = MediaBrowserState()
        media.register(in: store)
        let suite = "Screens.EditorInteractionChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let grid = SlideViewSettings(defaults: defaults)
        grid.register(in: store)
        let client = AssistantSession(store: store)
        func request(_ method: String, _ fields: JSONRecord = [:]) async throws -> JSONRecord {
            var params = fields
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                                "io.modelcontextprotocol/clientCapabilities": [:]] as JSONRecord
            let message: JSONRecord = ["id": 1, "jsonrpc": "2.0", "method": method, "params": params]
            let data = try JSONSerialization.data(withJSONObject: message)
            guard let reply = await client.response(to: data),
                  let decoded = try JSONSerialization.jsonObject(with: reply) as? JSONRecord,
                  let result = decoded["result"] as? JSONRecord else { throw StudioError("Missing response to \(method).") }
            return result
        }
        func call(_ name: String, _ fields: JSONRecord = [:]) async throws -> JSONRecord {
            let result = try await request("tools/call", ["name": name, "arguments": fields])
            guard let value = result["structuredContent"] as? JSONRecord else { throw StudioError("Failed \(name): \(result)") }
            return value
        }

        let catalog = try await request("tools/list")["tools"] as! [JSONRecord]
        let names = Set(catalog.compactMap { $0["name"] as? String })
        precondition(names.isSuperset(of: ["get_slide_editor", "set_slide_editor", "preview_slide_animations",
                                           "get_media_browser", "set_media_browser_search", "reset_thumbnail_size"]))
        let originalOutputs = store.outputs
        let slideID = try await call("add_slide", ["item_id": "amazing-grace", "label": "Parity"])["slide_id"] as! String
        let id = try await call("insert_slide_object", ["slide_id": slideID, "kind": "rectangle"])["object_id"] as! String
        _ = try await call("set_slide_editor", ["slide_id": slideID, "object_id": id, "object_ids": [id], "inspector": "Format"])
        let selection = editor.selection(in: store)
        precondition(selection.objectID == id && selection.arrangement == [id] && selection.page == .format)
        let invalid = try await request("tools/call", ["name": "set_slide_editor",
                                                       "arguments": ["object_id": "missing", "inspector": "Stage notes"]])
        precondition(invalid["isError"] as? Bool == true && editor.selection(in: store).page == .format)
        let text = try await call("insert_slide_object", ["slide_id": slideID, "kind": "text"])["object_id"] as! String
        _ = try await call("set_slide_editor", ["slide_id": slideID, "object_id": text, "font_query": "Helvetica"])
        let fonts = try await call("get_slide_editor")
        precondition(fonts["font_query"] as? String == "Helvetica" && fonts["font_browser_open"] as? Bool == true)
        let invalidFont = try await request("tools/call", ["name": "set_slide_editor",
                                                          "arguments": ["object_id": id, "font_browser_open": true]])
        precondition(invalidFont["isError"] as? Bool == true && editor.selection(in: store).objectID == text)
        _ = try await call("set_slide_editor", ["object_id": id])
        precondition(!editor.selection(in: store).fontBrowserOpen && editor.selection(in: store).fontQuery.isEmpty)
        editor.message = "A recoverable test message"
        let reported = try await call("get_slide_editor")
        precondition(reported["message"] as? String == editor.message)
        _ = try await call("dismiss_editor_message")
        precondition(editor.message == nil)
        _ = try await call("preview_slide_animations", ["slide_id": slideID])
        precondition(editor.selection(in: store).previewID != nil)
        try await Task.sleep(for: .milliseconds(700))
        let finished = try await call("get_slide_editor")
        precondition(finished["previewing"] as? Bool == false && store.outputs == originalOutputs)

        let filtered = try await call("set_media_browser_search", ["query": "aurora"])
        let entries = filtered["entries"] as! [JSONRecord]
        precondition(entries.count == 1 && entries[0]["theme"] as? String == "aurora" && media.entries(in: store).count == 1)
        _ = try await call("set_media_browser_search", ["query": ""])
        precondition(media.entries(in: store).count == SlideTheme.allCases.count + store.service.media.count)

        grid.setAvailableWidth(830)
        _ = try await call("set_slide_view", ["zoom": 1])
        let largest = try await call("get_slide_view")
        precondition(largest["columns"] as? Int == 2)
        let restored = try await call("reset_thumbnail_size")
        precondition(restored["columns"] as? Int == 3)
        grid.setAvailableWidth(600)
        let resized = try await call("get_slide_view")
        precondition(resized["columns"] as? Int == 3)
        precondition((restored["zoom"] as? Double) != (resized["zoom"] as? Double))
        print("Passed MCP editor focus, multi-selection, preview, media search and responsive grid reset.")
    }
}
