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
        try await verifyTimelineCommands(store: store, call: call)
        try await verifyTimecode(store: store, call: call)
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
    /// Builds, moves and clears a timeline through the same commands the Timeline's controls run.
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
