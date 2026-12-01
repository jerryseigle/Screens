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
        try await verifyThemeAndMediaControls(store, endpoint: endpoint)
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
    private static func verifyThemeAndMediaControls(_ store: StudioStore, endpoint: String) async throws {
        func call(_ name: String, _ arguments: JSONRecord = [:]) async throws -> JSONRecord {
            let messages: [JSONRecord] = Array(legacyRequests[1...2]) + [
                ["id": 3, "method": "tools/call", "params": ["name": name, "arguments": arguments]]
            ]
            let frames = try await Task.detached { try exchangeMessages(messages, endpoint: endpoint) }.value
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
        precondition(store.outputs == outputsBeforeEditing, "Editing a theme or draft must preserve live outputs.")

        let media = try await call("get_media_browser")
        let entries = media["entries"] as! [JSONRecord]
        let played = try await call("play_browser_media", ["entry_id": entries.first!["id"]!])
        precondition(played["target_output_ids"] as? [String] == media["target_output_ids"] as? [String])
        print("Passed MCP discovery, theme application, snapped editing and scoped Media playback.")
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
