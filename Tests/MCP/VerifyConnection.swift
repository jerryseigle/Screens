import Foundation
#if canImport(Screens)
import AppKit
import SwiftUI
@testable import Screens
#endif

/// Compile this file with Apple/Core, AssistantProtocol and LocalAssistantSocket, then run on macOS.
@main
struct VerifyConnection {
    @MainActor
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sc-\(UUID().uuidString.prefix(6))")
        #if canImport(Screens)
        precondition(CommandLine.arguments.contains("--screens-ui-test"), "Use isolated operator preferences.")
        _ = NSApplication.shared
        let store = ScreensSession.configured(StudioStore(storageURL: nil))
        #else
        let store = StudioStore(storageURL: nil)
        #endif
        store.registerNativeAsyncTool(name: "test_async", description: "Test a suspended provider call.",
                                      inputs: CommandField.structure([]), readOnly: true) { _ in
            try await Task.sleep(nanoseconds: 10_000_000)
            return ["completed": true]
        }
        let server = LocalAssistantSocket(store: store, directory: directory) { _ in }
        store.registerNativeTool(name: "test_revoke", description: "Stop the isolated test connection.",
                                 inputs: CommandField.structure([])) { _ in
            server.stop()
            return ["closed": true]
        }
        try server.start()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: directory)
        }
        let endpoint = server.endpoint.path
        let competing = LocalAssistantSocket(store: store, directory: directory) { _ in }
        do {
            try competing.start()
            fatalError("Two servers acquired the same live socket.")
        } catch {
            precondition(FileManager.default.fileExists(atPath: endpoint))
        }
        var mode = stat()
        precondition(lstat(endpoint, &mode) == 0 && mode.st_mode & 0o777 == 0o600)
        let responses = try await Task.detached { try exchangeMessages(legacyRequests, endpoint: endpoint) }.value
        precondition(responses.compactMap { $0["id"] as? Int } == [1, 2, 3, 4, 5, 6])
        precondition((responses[0]["error"] as? [String: Any])?["code"] as? Int == -32600)
        let list = (responses[2]["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        precondition(list?.compactMap { $0["name"] as? String } == store.tools.compactMap { $0["name"] as? String })
        precondition((responses[3]["result"] as? [String: Any])?["structuredContent"] is [String: Any])
        precondition(store.service.title == "Evening Service")
        precondition((responses[4]["result"] as? [String: Any])?["isError"] as? Bool == true)
        precondition((responses[5]["error"] as? [String: Any])?["code"] as? Int == -32601)
        let scripture = store.service.items.first { $0.kind == .scripture }!.slides[0]
        let requests = modernRequests(slideID: scripture.id, first: store.outputs[0].id, second: store.outputs[1].id)
        let current = try await Task.detached { try exchangeMessages(requests, endpoint: endpoint) }.value
        precondition(current.count == 5)
        precondition((current[0]["result"] as? [String: Any])?["supportedVersions"] as? [String] == ["2026-07-28", "2025-11-25", "2025-06-18"])
        precondition((current[1]["result"] as? [String: Any])?["resultType"] as? String == "complete")
        precondition((current[2]["error"] as? [String: Any])?["code"] as? Int == -32022)
        precondition(store.service.title == "Morning Service")
        precondition(store.outputs[0].live?.slide == scripture && store.outputs[0].live?.backgroundOnly == false)
        precondition(store.outputs[1].live?.slide == scripture && store.outputs[1].live?.backgroundOnly == true)
        let asyncResult = (current[4]["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
        precondition(asyncResult?["completed"] as? Bool == true)
        #if canImport(Screens)
        try await verifyOperatorControls(store, endpoint: endpoint)
        try await verifyThemeAndMediaControls(store, endpoint: endpoint, catalog: list!)
        #endif
        let shutdownRequest = ["id": 4, "method": "tools/call", "params": ["name": "test_revoke"]] as [String: Any]
        let closing = try await Task.detached {
            try exchangeMessages(Array(legacyRequests[1...2]) + [shutdownRequest], endpoint: endpoint)
        }.value
        let acknowledgement = (closing.last?["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
        precondition(acknowledgement?["closed"] as? Bool == true && !FileManager.default.fileExists(atPath: endpoint))
        print("Passed MCP discovery, editing, independent outputs, asynchronous tools, validation and piped EOF.")
    }

    #if canImport(Screens)
    @MainActor
    private static func verifyThemeAndMediaControls(_ store: StudioStore, endpoint: String, catalog: [JSONRecord]) async throws {
        func call(_ name: String, _ arguments: JSONRecord = [:]) async throws -> JSONRecord {
            let messages: [JSONRecord] = Array(legacyRequests[1...2]) + [
                ["id": 3, "method": "tools/call", "params": ["name": name, "arguments": arguments]]
            ]
            let frames = try await Task.detached { try exchangeMessages(messages, endpoint: endpoint) }.value
            if let reply = frames.last?["result"] as? JSONRecord, reply["isError"] as? Bool == true {
                let content = reply["content"] as? [JSONRecord]
                throw StudioError(name + " failed: " + (content?.first?["text"] as? String ?? "No detail"))
            }
            guard let reply = frames.last?["result"] as? JSONRecord, let data = reply["structuredContent"] as? JSONRecord,
                  let schema = store.tools.first(where: { $0["name"] as? String == name })?["outputSchema"] as? JSONRecord else {
                throw StudioError("Missing MCP result for " + name)
            }
            try CommandValidation.validate(data, schema: schema, key: name)
            return data
        }

        let outputsBeforeEditing = store.outputs
        let themes = try await call("list_presentation_themes")
        let layouts = themes["themes"] as! [JSONRecord]
        let layout = layouts.first!
        let browser = try await call("show_theme_browser", ["visible": true, "gallery_id": layout["gallery_id"]!, "scope": "slide"])
        precondition(browser["theme_browser_target_id"] as? String == store.selectedSlide?.id)
        let applied = try await call("apply_theme_browser_layout", ["theme_id": layout["theme_id"]!])
        let workspace = try await call("get_workspace_view")
        precondition(applied["theme_browser_status"] as? String == workspace["theme_browser_status"] as? String)
        _ = try await call("show_theme_browser", ["visible": false])
        let slide = store.selectedSlide!, object = slide.objects.first!
        _ = try await call("set_editor_canvas", ["snap": true, "grid_size": 120])
        let moved = try await call("drag_editor_object", ["slide_id": slide.id, "object_id": object.id,
                                                          "dx": 0.503 - object.x, "dy": 0.503 - object.y])
        precondition(moved["x"] as? Double == 0.5 && store.selectedSlide?.objects.first?.y == 0.5)
        try await verifyEditorGestures(itemID: store.selectedItem!.id, catalog: catalog, call: call)
        try await verifyConditionalCopies(itemID: store.selectedItem!.id, call: call)
        try await verifyRemovalConfirmation(itemID: store.selectedItem!.id, call: call)
        precondition(store.outputs == outputsBeforeEditing, "Editing a theme or draft must preserve live outputs.")

        let media = try await call("get_media_browser")
        let entries = media["entries"] as! [JSONRecord]
        let played = try await call("play_browser_media", ["entry_id": entries.first!["id"]!])
        precondition(played["target_output_ids"] as? [String] == media["target_output_ids"] as? [String])
        if let flag = CommandLine.arguments.firstIndex(of: "--video-fixture") {
            let url = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let imported = try await call("import_media", ["name": "MCP video", "mime_type": "video/mp4", "data": data.base64EncodedString()])
            let id = imported["media_id"] as! String
            let video = try await call("insert_slide_object", ["slide_id": store.selectedSlide!.id, "kind": "video", "media_id": id])
            let uses = try await call("get_media_uses", ["media_id": id])["locations"] as! [JSONRecord]
            precondition(uses.count == 1 && uses[0]["object_id"] as? String == video["object_id"] as? String)
            print("Passed MCP import and placement of a \(data.count)-byte MP4.")
        }
        print("Passed MCP discovery, theme application, snapped editing and scoped Media playback.")
    }

    @MainActor
    private static func verifyConditionalCopies(itemID: String, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let slideID = try await call("add_slide", ["item_id": itemID])["slide_id"] as! String
        let words = try await call("insert_slide_object", ["slide_id": slideID, "kind": "text", "text": "Verse"])["object_id"] as! String
        let rule: JSONRecord = ["conditions": [["type": "object_text", "state": "has_text", "object_id": words]]]
        let pathID = try await call("insert_slide_object", ["slide_id": slideID, "kind": "path", "visibility": rule,
                                                            "path_points": [["x": 0, "y": 0], ["x": 1, "y": 1]]])["object_id"] as! String
        let edited = try await call("edit_path_point", ["slide_id": slideID, "object_id": pathID, "index": 0, "action": "insert_after"])
        precondition((edited["path_points"] as? [JSONRecord])?.count == 3)
        let region = try await call("select_editor_region", ["slide_id": slideID, "x": 0, "y": 0, "width": 1920, "height": 1080])
        precondition(Set(region["object_ids"] as! [String]) == Set([words, pathID]))
        _ = try await call("add_canvas_guide", ["item_id": itemID, "orientation": "horizontal", "position": 350])
        _ = try await call("get_service", [:])
        let doc = try await call("export_service", [:])["document"] as! JSONRecord
        let items = doc["items"] as! [JSONRecord]
        let guides = items.first { $0["id"] as? String == itemID }!["guides"] as! [JSONRecord]
        precondition(guides.contains { $0["position"] as? Double == 350 })

        let clip = try await call("export_slide_clip", ["slide_id": slideID])["clip"] as! JSONRecord
        let pasted = try await call("paste_slide_clip", ["item_id": itemID, "clip": clip])["slide_id"] as! String
        func checkRule(_ slide: JSONRecord) {
            let objects = slide["objects"] as! [JSONRecord]
            let path = objects.first { $0["kind"] as? String == "path" }!
            let conditions = (path["visibility"] as! JSONRecord)["conditions"] as! [JSONRecord]
            let actual = objects.first { $0["text"] as? String == "Verse" }!["id"] as! String
            precondition(actual != words && conditions.first?["object_id"] as? String == actual)
        }
        let copied = try await call("export_slide_clip", ["slide_id": pasted])["clip"] as! JSONRecord
        checkRule(copied["slide"] as! JSONRecord)
        let layout = try await call("create_presentation_theme", ["name": "Conditional path", "source_slide_id": slideID])["theme_id"] as! String
        _ = try await call("add_canvas_guide", ["theme_id": layout, "orientation": "vertical", "position": 400])
        let themeGuides = try await call("get_presentation_theme", ["theme_id": layout])["guides"] as! [JSONRecord]
        precondition(themeGuides.count == 1 && themeGuides[0]["position"] as? Double == 400)
        let fresh = try await call("add_slide", ["item_id": itemID, "text": "Verse"])["slide_id"] as! String
        let preview = try await call("preview_presentation_theme", ["theme_id": layout, "slide_id": fresh])
        checkRule(preview["slide"] as! JSONRecord)
        print("Passed MCP schema checks for guided presentations, path clipboard copies and conditional theme previews.")
    }

    @MainActor
    private static func verifyRemovalConfirmation(itemID: String, call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        let asset = try await call("import_media", ["name": "Temporary media", "mime_type": "image/png", "data": pixel])["media_id"] as! String
        let entries = try await call("get_media_browser", [:])["entries"] as! [JSONRecord]
        precondition(entries.first { $0["media_id"] as? String == asset }?["can_remove"] as? Bool == true)
        precondition(entries.contains { $0["media_id"] == nil && $0["can_remove"] as? Bool == false })
        let first = try await call("add_slide", ["item_id": itemID])["slide_id"] as! String
        let second = try await call("add_slide", ["item_id": itemID, "theme": "aurora"])["slide_id"] as! String
        _ = try await call("set_slide_media", ["slide_id": first, "media_id": asset])
        let target: JSONRecord = ["kind": "media", "target_id": asset]
        let dialog = try await call("request_operator_removal", target)
        precondition(dialog["confirm_label"] as? String == "Remove from Library")
        let locations = (dialog["media_usage"] as! JSONRecord)["locations"] as! [JSONRecord]
        precondition(locations.count == 1 && locations[0]["slide_id"] as? String == first)
        _ = try await call("clear_slide_media", ["slide_id": first])
        _ = try await call("set_slide_media", ["slide_id": second, "media_id": asset])
        do {
            _ = try await call("resolve_operator_removal", ["target_id": asset, "confirm": true])
            preconditionFailure("Confirmation removed media from a different slide.")
        } catch {
            guard error.localizedDescription.contains("request removal again") else { throw error }
        }
        _ = try await call("request_operator_removal", target)
        _ = try await call("resolve_operator_removal", ["target_id": asset, "confirm": true])
        let copy = try await call("export_slide_clip", ["slide_id": second])["clip"] as! JSONRecord
        let cleared = copy["slide"] as! JSONRecord
        precondition(cleared["backgroundMediaID"] == nil && cleared["triggersTheme"] as? Bool == false)
        _ = try await call("undo", [:])
        let restored = try await call("get_media_uses", ["media_id": asset])["locations"] as! [JSONRecord]
        precondition(restored.count == 1 && restored[0]["slide_id"] as? String == second)
        print("Passed MCP media usage, confirmation and undo.")
    }

    @MainActor
    private static func verifyEditorGestures(itemID: String, catalog: [JSONRecord],
                                             call: (String, JSONRecord) async throws -> JSONRecord) async throws {
        func inputs(_ name: String) -> JSONRecord {
            let tool = catalog.first { $0["name"] as? String == name }
            let schema = tool?["inputSchema"] as? JSONRecord
            return schema?["properties"] as? JSONRecord ?? [:]
        }
        let moveInputs = inputs("drag_editor_object"), resizeInputs = inputs("resize_editor_object")
        precondition(moveInputs["constrain_axis"] != nil && moveInputs["preview_only"] != nil && resizeInputs["preview_only"] != nil)
        let handles = (resizeInputs["handle"] as? JSONRecord)?["enum"] as? [String] ?? []
        precondition(Set(handles) == Set(["top_left", "top", "top_right", "right", "bottom_right", "bottom", "bottom_left", "left"]))

        let slide = try await call("add_slide", ["item_id": itemID, "label": "Canvas commands"])
        let slideID = slide["slide_id"] as! String
        let shape = try await call("insert_slide_object", ["slide_id": slideID, "kind": "rectangle",
                                                           "x": 0.25, "y": 0.495, "width": 0.2, "height": 0.12])
        let objectID = shape["object_id"] as! String
        func readShape() async throws -> JSONRecord {
            let response = try await call("get_service", [:])
            let items = (response["service"] as! JSONRecord)["items"] as! [JSONRecord]
            let slides = items.flatMap { $0["slides"] as! [JSONRecord] }
            let objects = slides.first { $0["id"] as? String == slideID }!["objects"] as! [JSONRecord]
            return objects.first { $0["id"] as? String == objectID }!
        }
        func check(_ record: JSONRecord, _ field: String, _ expected: Double) {
            guard let actual = record[field] as? Double else { preconditionFailure("Missing numeric " + field) }
            precondition(abs(actual - expected) < 1e-9, "\(field) was \(actual), expected \(expected)")
        }
        func checkVerticalGuide(_ record: JSONRecord, position: Double) {
            let guides = record["guides"] as! [JSONRecord]
            let guide = guides.first { $0["orientation"] as? String == "vertical" && $0["slide"] as? Bool == true }!
            check(guide, "position", position)
            check(guide, "start", 0)
            check(guide, "end", 1)
        }
        _ = try await call("set_editor_canvas", ["snap": false, "show_guides": true, "center_guides": true, "edge_guides": true])
        // Horizontal travel is greater in pixels. The locked Y coordinate starts within snapping distance of center.
        var drag: JSONRecord = ["slide_id": slideID, "object_id": objectID, "dx": 0.247, "dy": 0.27,
                                "constrain_axis": true, "preview_only": true]
        let predictedMove = try await call("drag_editor_object", drag)
        checkVerticalGuide(predictedMove, position: 0.5)
        check(predictedMove, "x", 0.5)
        check(predictedMove, "y", 0.495)
        check(try await readShape(), "x", 0.25)
        drag["preview_only"] = false
        let moved = try await call("drag_editor_object", drag)
        checkVerticalGuide(moved, position: 0.5)
        let movedShape = try await readShape()
        check(movedShape, "x", 0.5)
        check(movedShape, "y", 0.495)

        // Drag the left handle almost to the slide edge. The right side stays at 0.6.
        var resize: JSONRecord = ["slide_id": slideID, "object_id": objectID, "handle": "left",
                                  "dx": -0.397, "dy": 0, "preview_only": true]
        let predictedResize = try await call("resize_editor_object", resize)
        checkVerticalGuide(predictedResize, position: 0)
        check(predictedResize, "x", 0.3)
        check(predictedResize, "width", 0.6)
        check(try await readShape(), "width", 0.2)
        resize["preview_only"] = false
        let resized = try await call("resize_editor_object", resize)
        checkVerticalGuide(resized, position: 0)
        let resizedShape = try await readShape()
        check(resizedShape, "x", 0.3)
        check(resizedShape, "width", 0.6)
        check(resizedShape, "height", 0.12)
        let bounds = try await call("get_editor_object_geometry", ["slide_id": slideID, "object_id": objectID])
        check(bounds, "width", 0.6)
        check(bounds, "height", 0.12)
        precondition(bounds["natural_height"] as? Bool == false && Set(bounds["resize_handles"] as! [String]) == Set(handles))
        let line = try await call("insert_slide_object", ["slide_id": slideID, "kind": "line"])
        let lineBounds = try await call("get_editor_object_geometry", ["slide_id": slideID, "object_id": line["object_id"]!])
        precondition(Set(lineBounds["resize_handles"] as! [String]) == Set(["left", "right"]))
        let text = try await call("add_text", ["slide_id": slideID, "text": "First line\nSecond line"])
        let textBounds = try await call("get_editor_object_geometry", ["slide_id": slideID, "object_id": text["object_id"]!])
        precondition(textBounds["natural_height"] as? Bool == true && (textBounds["height"] as! Double) > 0)
        print("Passed MCP canvas gesture discovery, constrained dragging, handle resizing, guide spans and preview readback.")
    }

    @MainActor
    private static func verifyOperatorControls(_ store: StudioStore, endpoint: String) async throws {
        let calls: [(String, JSONRecord)] = [
            ("show_media_browser", ["visible": true]),
            ("set_slide_view", ["zoom": 0.625]),
            ("get_slide_view", [:]),
            ("set_slide_view", ["zoom": 1]),
            ("set_operator_appearance", ["typeface": "rounded", "motion_enabled": false, "colors": ["accent": "#1886AB"], "dimensions": ["checker_columns": 32]]),
            ("set_operator_appearance", ["colors": ["accent": "invalid"], "dimensions": ["checker_columns": 12]]),
            ("get_operator_appearance", [:]),
            ("open_workspace_view", ["view": "appearance"]),
            ("set_chat_app", ["arrange": false]),
            ("get_chat_app", [:]),
            ("reset_thumbnail_size", [:]),
            ("show_media_browser", ["visible": false])
        ]
        let messages: [JSONRecord] = Array(legacyRequests[1...2]) + calls.enumerated().map { index, call in
            ["id": index + 3, "method": "tools/call", "params": ["name": call.0, "arguments": call.1]]
        }
        let frames = try await Task.detached { try exchangeMessages(messages, endpoint: endpoint) }.value
        precondition(frames.count == calls.count + 1)
        var states: [JSONRecord] = []
        for (index, call) in calls.enumerated() {
            let result = frames[index + 1]["result"] as! JSONRecord
            if index == 5 {
                precondition(result["isError"] as? Bool == true)
                states.append([:])
                continue
            }
            let state = result["structuredContent"] as! JSONRecord
            let tool = store.tools.first { $0["name"] as? String == call.0 }!
            try CommandValidation.validate(state, schema: tool["outputSchema"] as! JSONRecord, key: call.0)
            states.append(state)
        }
        precondition(states[0]["media_open"] as? Bool == true && states[11]["media_open"] as? Bool == false)
        precondition(states[2]["zoom"] as? Double == 0.625 && states[3]["columns"] as? Int == 2)
        precondition(states[6]["typeface"] as? String == "rounded" && OperatorAppearance.shared.typeface == .rounded)
        precondition(states[6]["motion_enabled"] as? Bool == false && !OperatorAppearance.shared.motionEnabled)
        precondition((states[6]["colors"] as? [String: String])?["accent"] == "#1886AB")
        precondition(OperatorAppearance.shared.hex(.accent) == "#1886AB" && OperatorAppearance.shared.number(.checkerColumns) == 32)
        precondition(states[7]["view"] as? String == "appearance" && DeskNavigation.shared.destination == .appearance)
        precondition(states[9]["arrange"] as? Bool == false && !ChatAppSettings.shared.arrange)
        let slide = store.service.items.flatMap(\.slides).first { !$0.hasAssignedMedia }!
        func patternRow() -> [UInt8] {
            let preview = SlideCanvas(slide: slide, backgroundOnly: true, showTransparency: true)
                .frame(width: 384, height: 216)
            let renderer = ImageRenderer(content: preview)
            renderer.scale = 1
            let image = NSBitmapImageRep(cgImage: renderer.cgImage!)
            return (0..<image.pixelsWide).map {
                let color = image.colorAt(x: $0, y: 2)!.usingColorSpace(.sRGB)!
                return UInt8((color.redComponent * 255).rounded())
            }
        }
        let adjusted = patternRow()
        _ = try store.perform("reset_operator_appearance")
        precondition(OperatorAppearance.shared.motionEnabled)
        precondition(OperatorAppearance.shared.hex(.accent) == OperatorAppearance.Tone.accent.standard)
        let original = patternRow()
        func changes(in row: [UInt8]) -> Int { zip(row, row.dropFirst()).filter { $0 != $1 }.count }
        precondition(changes(in: original) == 47 && changes(in: adjusted) == 31, "Transparent thumbnails must draw the requested square size.")
        print("Passed app command discovery and operator changes through a real MCP connection.")
    }
    #endif

    private static var legacyRequests: [[String: Any]] {
        [
            ["id": 1, "method": "tools/list"],
            ["id": 2, "method": "initialize", "params": [
                "protocolVersion": "2025-11-25", "capabilities": [:], "clientInfo": ["name": "Screens tests", "version": "1"]
            ]],
            ["method": "notifications/initialized"],
            ["id": 3, "method": "tools/list"],
            ["id": 4, "method": "tools/call", "params": ["name": "rename_service", "arguments": ["title": "Evening Service"]]],
            ["id": 5, "method": "tools/call", "params": ["name": "rename_service", "arguments": ["title": 99]]],
            ["id": 6, "method": "missing/method"]
        ]
    }

    private static func modernRequests(slideID: String, first: String, second: String) -> [[String: Any]] {
        let metadata: [String: Any] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                                      "io.modelcontextprotocol/clientInfo": ["name": "Screens test", "version": "1"],
                                      "io.modelcontextprotocol/clientCapabilities": [:]]
        return [
            ["id": 1, "method": "server/discover", "params": ["_meta": metadata]],
            ["id": 2, "method": "tools/call", "params": ["_meta": metadata, "name": "rename_service", "arguments": ["title": "Morning Service"]]],
            ["id": 3, "method": "tools/list", "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "unknown"]]],
            ["id": 4, "method": "tools/call", "params": ["_meta": metadata, "name": "route_outputs", "arguments": ["assignments": [
                ["output_id": first, "slide_id": slideID], ["output_id": second, "slide_id": slideID, "background_only": true]
            ]]]],
            ["id": 5, "method": "tools/call", "params": ["_meta": metadata, "name": "test_async"]]
        ]
    }

    private static func exchangeMessages(_ messages: [[String: Any]], endpoint: String) throws -> [[String: Any]] {
        var frames = Data()
        for var message in messages {
            message["jsonrpc"] = "2.0"
            frames.append(try JSONSerialization.data(withJSONObject: message))
            frames.append(10)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        process.arguments = ["-U", endpoint]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
            if process.isRunning { process.terminate() }
        }
        try input.fileHandleForWriting.write(contentsOf: frames)
        try input.fileHandleForWriting.close()
        let bytes = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, "The stdio client failed or timed out.")
        return try bytes.split(separator: 10).map { frame in
            try JSONSerialization.jsonObject(with: Data(frame)) as! [String: Any]
        }
    }
}
