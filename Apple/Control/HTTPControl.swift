import Foundation
import Network
#if os(macOS)
import SystemConfiguration
#else
import UIKit
#endif

/// HTTP control and the presentation API. Each connection carries one request and is then closed.
///
/// The HTTP port answers:
///   GET  /command?text=next           any text command
///   POST /api/commands                {"command": "run_macro", "arguments": {...}}: any Screens command
///   GET  /api/tools                   every command with its inputs
///   GET  /api/status                  what each display is showing
///
/// The presentation API port answers the requests that ProPresenter's published network API documents
/// (openapi.propresenter.com), so playback and show apps built for that API can drive Screens unchanged:
/// next and previous, triggering a slide or a group, macros, Looks, clearing layers, timers, messages,
/// overlays (props), the stage message and the live slide's text.
@MainActor
enum HTTPControl {
    struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: Data
    }

    static func serve(_ connection: NWConnection, api: Bool) {
        read(connection, buffer: Data()) { request in
            guard let request else { connection.cancel(); return }
            Task { @MainActor in
                let response = await respond(to: request, api: api)
                var head = "HTTP/1.1 \(response.status) \(reason(response.status))\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n"
                if !response.body.isEmpty { head += "Content-Type: \(response.type)\r\n" }
                head += "Access-Control-Allow-Origin: null\r\n\r\n"
                connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    private static func read(_ connection: NWConnection, buffer: Data, done: @escaping @Sendable (Request?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
            let pending = buffer + (data ?? Data())
            guard pending.count < 1_048_576 else { done(nil); return }
            if let request = parse(pending) { done(request); return }
            if complete || error != nil { done(nil); return }
            read(connection, buffer: pending, done: done)
        }
    }

    nonisolated static func parse(_ data: Data) -> Request? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<split.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        let target = String(first[1])
        let components = URLComponents(string: "http://screens" + target)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return Request(method: String(first[0]).uppercased(), path: components?.path ?? target, query: query, headers: headers, body: Data(body.prefix(length)))
    }

    private static func reason(_ status: Int) -> String {
        [200: "OK", 204: "No Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 500: "Internal Server Error"][status] ?? "OK"
    }

    struct Response {
        var status = 200
        var body = Data()
        var type = "application/json"
        static func json(_ value: Any, status: Int = 200) -> Response {
            Response(status: status, body: (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data())
        }
        static func text(_ value: String, status: Int = 200) -> Response { Response(status: status, body: Data(value.utf8), type: "text/plain; charset=utf-8") }
        static let none = Response(status: 204)
    }

    private static func respond(to request: Request, api: Bool) async -> Response {
        // A web page on another site cannot drive Screens: browsers send an Origin header and controllers do not.
        if let origin = request.headers["origin"], !origin.contains("localhost"), !origin.contains("127.0.0.1"), origin != "null" {
            return .text("Requests from web pages are refused.", status: 403)
        }
        guard let store = ScreensSessionAccess.store else { return .text("Screens is starting.", status: 500) }
        do {
            return api ? try await PresentationAPI.respond(to: request, store: store) : try await control(request, store: store)
        } catch {
            ShowAutomation.shared.log(api ? "Presentation API" : "HTTP", request.path + ": " + error.localizedDescription, ok: false)
            return .json(["error": error.localizedDescription], status: 400)
        }
    }

    private static func control(_ request: Request, store: StudioStore) async throws -> Response {
        switch (request.method, request.path) {
        case ("GET", "/command"), ("POST", "/command"):
            let text = request.query["text"] ?? String(decoding: request.body, as: UTF8.self)
            return .json(["ok": true, "result": try await ControlInbox.shared.handleText(text, source: "HTTP")])
        case ("POST", "/api/commands"):
            guard let record = try JSONSerialization.jsonObject(with: request.body) as? JSONRecord, let name = record["command"] as? String else {
                return .json(["error": "Send {\"command\": name, \"arguments\": {...}}."], status: 400)
            }
            ControlInbox.shared.receive(ControlTrigger(kind: .text, text: name), source: "HTTP", handled: name)
            let result = try await ThisMac.$only.withValue(true) { try await store.performAsync(name, record["arguments"] as? JSONRecord ?? [:], source: "HTTP") }
            return .json(result)
        case ("GET", "/api/tools"): return .json(["tools": store.tools])
        case ("GET", "/api/status"):
            return .json(["outputs": store.outputs.map { output in
                var record: JSONRecord = ["id": output.id, "name": output.name, "summary": output.contentSummary,
                                          "active": LiveChannel.allCases.filter(output.isActive).map(\.rawValue)]
                record["slide"] = output.visibleForeground?.slide.text
                return record
            }])
        case ("GET", "/"): return .text("Screens control. Try GET /command?text=next, GET /api/status or POST /api/commands.")
        default: return .json(["error": "Not found"], status: 404)
        }
    }
}

/// The ProPresenter-compatible requests. Screens answers them from its own service: a "presentation" is a
/// presentation in the open service, a "playlist" is a scheduled service, and "props" are saved overlays.
@MainActor
enum PresentationAPI {
    /// The Mac's name, read once. Looking up the network host name can wait on the network, so it is never used here.
    static let computerName: String = {
        #if os(macOS)
        return (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Screens"
        #else
        return UIDevice.current.name
        #endif
    }()

    static func respond(to request: HTTPControl.Request, store: StudioStore) async throws -> HTTPControl.Response {
        let parts = request.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let session = store.session
        let setup = store.showSetup
        func run(_ name: String, _ args: JSONRecord = [:]) async throws -> HTTPControl.Response {
            _ = try await ThisMac.$only.withValue(true) { try await store.performAsync(name, args, source: "Presentation API") }
            ShowAutomation.shared.log("Presentation API", request.path, ok: true)
            return .none
        }
        func find<T>(_ items: [T], _ id: KeyPath<T, String>, _ name: KeyPath<T, String>, _ key: String) -> T? {
            if let index = Int(key), items.indices.contains(index) { return items[index] }
            return items.first { $0[keyPath: id] == key } ?? items.first { $0[keyPath: name].localizedCaseInsensitiveCompare(key) == .orderedSame }
        }
        func identifier(_ uuid: String, _ name: String, _ index: Int) -> JSONRecord { ["uuid": uuid, "name": name, "index": index] }
        let live = session.service.items.first { $0.slides.contains { $0.id == session.currentServicePlaybackSlideID } }
        let focused = session.service.items.first { $0.id == session.selectedItemID } ?? live

        guard parts.first == "v1" || parts == ["version"] else { return .json(["error": "Not found"], status: 404) }
        if parts == ["version"] {
            return .json(["name": Self.computerName, "platform": "mac", "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
                          "host_description": "Screens", "api_version": "v1"])
        }
        let path = Array(parts.dropFirst())
        switch path {
        case ["trigger", "next"], ["presentation", "active", "next", "trigger"], ["presentation", "focused", "next", "trigger"]:
            return try await run("step_service_playback", ["action": "next_slide"])
        case ["trigger", "previous"], ["presentation", "active", "previous", "trigger"], ["presentation", "focused", "previous", "trigger"]:
            return try await run("step_service_playback", ["action": "previous_slide"])
        case ["status", "slide"]:
            let current = store.outputs.compactMap(\.visibleForeground).first
            let nextID = try? session.nextServiceSlide(for: "next_slide")
            let next = session.service.items.flatMap(\.slides).first { $0.id == nextID }
            func slide(_ value: StudioSlide?) -> JSONRecord { ["text": value?.text ?? "", "notes": value?.stageNotes ?? "", "uuid": value?.id ?? ""] }
            return .json(["current": slide(current?.slide), "next": slide(next)])
        case ["presentation", "active"], ["presentation", "focused"]:
            guard let item = path[1] == "active" ? live : focused else { return .json(["presentation": NSNull()]) }
            return .json(["presentation": ["id": identifier(item.id, item.title, session.service.items.firstIndex { $0.id == item.id } ?? 0),
                                           "groups": (item.sections ?? []).map { section in
                                               ["name": section.name, "color": section.color, "slides": item.slides.filter { $0.groupID == section.id }.map { ["text": $0.text, "label": $0.label] }]
                                           },
                                           "has_timeline": item.timing != nil]])
        case ["macros"]:
            return .json(setup.macros.enumerated().map { ["id": identifier($1.id, $1.name, $0), "color": $1.color] })
        case ["looks"]:
            return .json((session.savedLooks ?? []).enumerated().map { ["id": identifier($1.id, $1.name, $0)] })
        case ["look", "current"]:
            let look = session.savedLooks?.first { $0.id == session.activeLookPresetID }
            return .json(["id": identifier(look?.id ?? "", look?.name ?? "Custom", 0)])
        case ["timers"]:
            return .json(setup.timers.enumerated().map { ["id": identifier($1.id, $1.name, $0), "allows_overrun": $1.overrun] })
        case ["timers", "current"]:
            return .json(setup.timers.map { timer in
                ["id": identifier(timer.id, timer.name, 0), "time": TimerClock.display(timer, run: store.showLive.timers[timer.id], setup: setup),
                 "state": store.showLive.timers[timer.id]?.running == true ? "running" : "stopped"]
            })
        case ["props"]:
            return .json(setup.overlays.enumerated().map { ["id": identifier($1.id, $1.name, $0)] })
        case ["messages"]:
            return .json(setup.messages.enumerated().map { ["id": identifier($1.id, $1.name, $0), "message": $1.template] })
        case ["stage", "message"]:
            switch request.method {
            case "PUT", "POST":
                let text = (try? JSONSerialization.jsonObject(with: request.body) as? String) ?? String(decoding: request.body, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
                return try await run("show_stage_message", ["text": text])
            case "DELETE": return try await run("hide_stage_message")
            default: return .json(store.outputs.compactMap { $0.channels?.stage }.first ?? "")
            }
        default: break
        }
        // Requests with an ID in them.
        switch (path.first, path.count) {
        case ("clear", 3) where path[1] == "layer":
            let layers = ["slide": "slide", "media": "media", "video_input": "video", "props": "overlay", "messages": "message", "announcements": "announcement", "audio": "audio"]
            guard let layer = layers[path[2]] else { return .json(["error": "Unknown layer"], status: 400) }
            if layer == "audio" { _ = try? await ThisMac.$only.withValue(true) { try await store.performAsync("stop_music", [:], source: "Presentation API") } }
            return try await run("clear_service_layers", ["channels": [layer]])
        case ("macro", 3) where path[2] == "trigger":
            guard let macro = find(setup.macros, \.id, \.name, path[1]) else { return .json(["error": "No such macro"], status: 404) }
            return try await run("run_macro", ["macro_id": macro.id])
        case ("look", 3) where path[2] == "trigger":
            guard let look = find(session.savedLooks ?? [], \.id, \.name, path[1]) else { return .json(["error": "No such look"], status: 404) }
            return try await run("apply_look_preset", ["preset_id": look.id])
        case ("timer", 3):
            guard let timer = find(setup.timers, \.id, \.name, path[1]), ["start", "stop", "reset"].contains(path[2]) else { return .json(["error": "No such timer"], status: 404) }
            return try await run(path[2] + "_timer", ["timer_id": timer.id])
        case ("prop", 3):
            guard let overlay = find(setup.overlays, \.id, \.name, path[1]) else { return .json(["error": "No such prop"], status: 404) }
            return try await run(path[2] == "clear" ? "hide_overlay" : "show_overlay", ["overlay_id": overlay.id])
        case ("message", 3):
            guard let message = find(setup.messages, \.id, \.name, path[1]) else { return .json(["error": "No such message"], status: 404) }
            if path[2] == "clear" { return try await run("hide_message") }
            var values: [String: String] = [:]
            if let tokens = try? JSONSerialization.jsonObject(with: request.body) as? [JSONRecord] {
                for token in tokens { if let name = token["name"] as? String, let text = (token["text"] as? JSONRecord)?["text"] as? String { values[name] = text } }
            }
            return try await run("show_message", ["message_id": message.id, "values": values])
        case ("presentation", 4) where path[3] == "trigger":
            // /presentation/{id or active or focused}/{slide index}/trigger
            let item = path[1] == "active" ? live : path[1] == "focused" ? focused : find(session.service.items, \.id, \.title, path[1])
            guard let item, let index = Int(path[2]) else { return .json(["error": "No such presentation or slide"], status: 404) }
            let order = item.playOrder
            guard order.indices.contains(index) else { return .json(["error": "No such slide"], status: 404) }
            return try await run("take_service_slide", ["slide_id": item.slides[order[index].slideIndex].id])
        case ("presentation", 5) where path[2] == "group" && path[4] == "trigger":
            let item = path[1] == "active" ? live : path[1] == "focused" ? focused : find(session.service.items, \.id, \.title, path[1])
            guard let item else { return .json(["error": "No such presentation"], status: 404) }
            return try await run("go_to_section", ["section": path[3], "item_id": item.id])
        case ("presentation", 3) where path[2] == "focus":
            guard let item = find(session.service.items, \.id, \.title, path[1]) else { return .json(["error": "No such presentation"], status: 404) }
            return try await run("select_item", ["item_id": item.id])
        default:
            return .json(["error": "Screens does not answer \(request.path)."], status: 404)
        }
    }
}
