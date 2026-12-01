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
        let suite = "Screens.EditorInteractionChecks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let grid = SlideViewSettings(defaults: defaults)
        let playback = PlaybackButtonSettings(defaults: defaults)
        playback.register(in: store)
        media.register(in: store, playback: playback)
        grid.register(in: store, playback: playback)
        let broadcast = BroadcastCoordinator(defaults: defaults)
        broadcast.register(in: store)
        let transitionSettings = TransitionSettings(defaults: defaults)
        transitionSettings.register(in: store)
        TransitionWorkspace(settings: transitionSettings).register(in: store)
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
        precondition(largest["column_spacing"] as? Double == OperatorAppearance.shared.number(.gridGutter))
        let restored = try await call("reset_thumbnail_size")
        precondition(restored["columns"] as? Int == 3)
        grid.setAvailableWidth(600)
        let resized = try await call("get_slide_view")
        precondition(resized["columns"] as? Int == 3)
        precondition((restored["zoom"] as? Double) != (resized["zoom"] as? Double))
        grid.currentPhoneLayout = true
        let phone = try await call("set_slide_view", ["layout": "automatic"])
        precondition(phone["effective_layout"] as? String == "list")
        let explicitGrid = try await call("set_slide_view", ["layout": "grid"])
        precondition(explicitGrid["effective_layout"] as? String == "grid")

        let song = store.service.items.first { $0.id == "amazing-grace" }!
        _ = try await call("set_presentation_auto_advance", ["item_id": song.id, "seconds": 60, "loop": true])
        _ = try await call("take_service_slide", ["slide_id": song.slides.last!.id])
        let loop = try await call("get_slide_view")
        precondition(loop["live_slide_id"] as? String == song.slides.last!.id)
        precondition(loop["next_slide_id"] as? String == song.slides.first!.id)
        precondition(loop["live_item_id"] as? String == song.id)
        precondition(loop["next_item_id"] as? String == store.service.playableItem(after: song.id)?.id)
        _ = try await call("set_playback_scope", ["scope": "selected_output"])
        _ = try await call("show_slide", ["output_id": store.selectedOutput!.id, "slide_id": song.slides[1].id])
        let direct = try await call("get_slide_view")
        precondition(direct["live_slide_id"] as? String == song.slides[1].id)
        precondition(direct["next_slide_id"] as? String == song.slides[2].id)

        let mediaTarget = try await call("get_media_browser")
        let played = try await call("play_browser_media", ["entry_id": "theme:aurora"])
        precondition(played["target_output_ids"] as? [String] == [store.selectedOutput!.id])
        precondition(mediaTarget["target_output_ids"] as? [String] == played["target_output_ids"] as? [String])
        let afterPlay = try await call("get_media_browser")
        precondition(afterPlay["playing_id"] as? String == "theme:aurora")

        let idle = try await call("get_broadcast_status")
        precondition(idle["settings_editable"] as? Bool == true && idle["configuring"] as? Bool == false)
        let rejectedShare = try await request("tools/call", ["name": "set_recording_share_picker", "arguments": ["open": true]])
        precondition(rejectedShare["isError"] as? Bool == true)
        let rejectedStatus = try await call("get_broadcast_status")
        precondition(broadcast.displayedIssue != nil && rejectedStatus["studio_issue"] as? String == broadcast.displayedIssue)
        _ = try await call("set_recording_share_picker", ["open": false])
        let dismissed = try await call("get_broadcast_status")
        precondition(dismissed["studio_issue"] as? String == "")
        let layer = try await call("open_transition_controls", ["scope": "toolbar", "channel": "slide"])
        precondition(layer["channels"] as? [String] == ["slide", "media"] && layer["editable"] as? Bool == true)
        _ = try await call("set_transition", ["channel": "slide", "kind": "dissolve", "duration": 0.35])
        let invalidTime = try await request("tools/call", ["name": "edit_transition_duration_field", "arguments": ["action": "commit", "text": "99"]])
        precondition(invalidTime["isError"] as? Bool == true)
        let transitionIssue = try await call("get_transition_view")
        precondition(transitionIssue["issue"] as? String != nil)
        _ = try await call("edit_transition_duration_field", ["action": "cancel"])
        let recoveredTransition = try await call("get_transition_view")
        precondition(recoveredTransition["issue"] == nil)
        print("Passed MCP editor, media search, grid sizing, live and next cues, and Broadcast Studio feedback checks.")
    }
}
