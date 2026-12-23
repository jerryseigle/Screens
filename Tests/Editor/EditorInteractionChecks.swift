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
        PenTool().register(in: store)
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
        precondition(names.isSuperset(of: ["get_slide_editor", "set_slide_editor", "preview_slide_animations", "get_object_format",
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
        let textFormat = try await call("get_object_format", ["object_id": text])
        let inspected = textFormat["object"] as! JSONRecord
        let style = inspected["style"] as! JSONRecord
        precondition(inspected["weight"] as? String == "semibold" && inspected["opacity"] as? Double == 1)
        precondition(style["fill_style"] as? String == "none" && style["vertical_alignment"] as? String == "middle")
        precondition(style["text_shadow_enabled"] == nil && style["shadow_opacity"] as? Double == 0.5)
        let unset = Set(textFormat["unset_style"] as! [String])
        precondition(unset.union(style.keys) == ObjectStyleOptions.names && unset.isDisjoint(with: style.keys))
        let layout = try await call("create_presentation_theme", ["name": "Format audit"])["theme_id"] as! String
        let line = try await call("add_theme_element", ["theme_id": layout, "kind": "line", "color": "#AB1234"])["element_id"] as! String
        let themeTarget: JSONRecord = ["theme_id": layout, "element_id": line]
        let lineRead = try await call("get_object_format", themeTarget)
        let lineFormat = (lineRead["object"] as! JSONRecord)["style"] as! JSONRecord
        precondition(lineFormat["stroke_width"] as? Double == 6 && lineFormat["stroke_color"] as? String == "#AB1234")
        _ = try await call("edit_theme_element", ["theme_id": layout, "element_id": line, "stroke_width": 2.5])
        let changed = try await call("get_object_format", themeTarget)
        precondition((changed["style_overrides"] as! [String]).contains("stroke_width"))
        precondition(((changed["object"] as! JSONRecord)["style"] as! JSONRecord)["stroke_width"] as? Double == 2.5)
        try await verifyAllStyleOptions(slideTarget: ["object_id": text], themeTarget: themeTarget, call: call)
        try await verifyEditorActions(slideID: slideID, sourceID: text, themeID: layout, elementID: line, call: call)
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
        _ = try await call("edit_slide_object", ["object_id": id, "animation": "none", "build_delay": 0.2,
                                                "exit_after": 0.3, "exit_animation": "fade", "exit_duration": 0.2])
        let preview = try await call("preview_slide_animations", ["slide_id": slideID])
        precondition(abs((preview["preview_duration"] as! Double) - 0.9) < 0.0001)
        try await Task.sleep(for: .milliseconds(650))
        let pending = try await call("get_slide_editor")
        precondition(pending["previewing"] as? Bool == true)
        try await Task.sleep(for: .milliseconds(350))
        let ended = try await call("get_slide_editor")
        precondition(ended["previewing"] as? Bool == false && store.outputs == originalOutputs)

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
        let automatic = try await call("set_slide_view", ["layout": "automatic"])
        precondition(automatic["effective_layout"] as? String == "grid")
        let list = try await call("set_slide_view", ["layout": "list"])
        precondition(list["effective_layout"] as? String == "list")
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

    @MainActor static func verifyEditorActions(slideID: String, sourceID: String, themeID: String, elementID: String,
                                              call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        _ = try await call("edit_slide_object", ["object_id": sourceID, "text": "Duplicate me", "locked": true])
        let copy = try await call("duplicate_slide_object", ["object_id": sourceID])["object_id"] as! String
        let copyFormat = try await call("get_object_format", ["object_id": copy])["object"] as! JSONRecord
        precondition(copy != sourceID && copyFormat["text"] as? String == "Duplicate me")
        precondition((copyFormat["style"] as! JSONRecord)["locked"] as? Bool == true)
        let unlocked = try await call("unlock_all_editor_objects", ["slide_id": slideID])
        precondition(unlocked["unlocked"] as? Int == 2)
        for id in [sourceID, copy] {
            let format = try await call("get_object_format", ["object_id": id])["object"] as! JSONRecord
            precondition((format["style"] as! JSONRecord)["locked"] as? Bool == false)
        }

        let guide = try await call("add_canvas_guide", ["theme_id": themeID, "orientation": "vertical", "position": 200])["guide_id"] as! String
        _ = try await call("move_canvas_guide", ["theme_id": themeID, "guide_id": guide, "position": 405.5])
        let guides = try await call("list_canvas_guides", ["theme_id": themeID])["guides"] as! [JSONRecord]
        precondition(guides.first { $0["id"] as? String == guide }?["position"] as? Double == 405.5)
        for mode in ["preview", "layout"] {
            _ = try await call("set_theme_editor_mode", ["mode": mode])
            let read = try await call("list_presentation_themes", [:])
            precondition(read["editor_mode"] as? String == mode)
        }
        let before = try await call("get_presentation_theme", ["theme_id": themeID])["elements"] as! [JSONRecord]
        _ = try await call("remove_theme_element", ["theme_id": themeID, "element_id": elementID])
        let after = try await call("get_presentation_theme", ["theme_id": themeID])["elements"] as! [JSONRecord]
        precondition(after.count == before.count - 1 && !after.contains { $0["id"] as? String == elementID })

        _ = try await call("set_pen_tool", ["active": true])
        for position in [0.1, 0.2, 0.3] {
            _ = try await call("add_pen_point", ["x": position, "y": position])
        }
        _ = try await call("remove_last_pen_point", [:])
        let drawing = try await call("get_pen_tool", [:])
        precondition(drawing["slide_id"] as? String == slideID)
        precondition((drawing["points"] as! [JSONRecord]).compactMap { $0["x"] as? Double } == [0.1, 0.2])
        let path = try await call("finish_pen_path", ["closed": false])["object_id"] as! String
        _ = try await call("set_path_point_editing", ["object_id": path])
        let editing = try await call("get_pen_tool", [:])
        precondition(editing["editing_object_id"] as? String == path)
        _ = try await call("set_path_point_editing", ["object_id": ""])
        let done = try await call("get_pen_tool", [:])
        precondition(done["editing_object_id"] == nil)
    }

    @MainActor static func verifyAllStyleOptions(slideTarget: JSONRecord, themeTarget: JSONRecord,
                                                call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        let asset = try await call("import_media", ["name": "Format sample", "mime_type": "image/png", "data": pixel])
        var edits: JSONRecord = [:]
        for option in ObjectStyleOptions.all {
            switch option.kind {
            case .number(let range, let whole):
                let midpoint = (range.lowerBound + range.upperBound) / 2
                edits[option.name] = whole ? midpoint.rounded() : midpoint
            case .flag: edits[option.name] = true
            case .choice(let choices): edits[option.name] = choices.last!
            case .color: edits[option.name] = "#123456"
            case .text:
                switch option.name {
                case "web_url": edits[option.name] = "https://example.com"
                case "fill_media_id": edits[option.name] = asset["media_id"]
                case "fill_output_id": edits[option.name] = "main"
                default: edits[option.name] = "sample"
                }
            }
        }
        for (command, target) in [("edit_slide_object", slideTarget), ("edit_theme_element", themeTarget)] {
            _ = try await call(command, target.merging(edits) { _, value in value })
            let result = try await call("get_object_format", target)
            let style = (result["object"] as! JSONRecord)["style"] as! JSONRecord
            precondition((result["style_overrides"] as! [String]) == edits.keys.sorted())
            precondition(NSDictionary(dictionary: style).isEqual(to: edits))
            _ = try await call(command, target.merging(["reset_style": ["all"]]) { _, value in value })
            let reset = try await call("get_object_format", target)
            precondition((reset["style_overrides"] as! [String]).isEmpty)
        }
    }
}
