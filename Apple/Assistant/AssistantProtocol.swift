import Foundation

/// A session belongs to one client connection. The store owns every tool definition and handler.
@MainActor
final class AssistantSession {
    private enum Phase { case new, negotiated, ready }
    private var phase = Phase.new
    private let store: StudioStore
    private let modernVersion = "2026-07-28"
    private let legacyVersions = ["2025-11-25", "2025-06-18"]
    private let serverInfo = ["name": "Screens", "version": "1.0"]
    private let instructions = "Read the current service and output IDs before editing or sending a slide live. Display commands can change a live audience screen."

    /// `greeted` is for requests Screens Cloud passes on, which come after it has started the session itself.
    init(store: StudioStore, greeted: Bool = false) {
        self.store = store
        if greeted { phase = .ready }
    }

    /// Returns nil for a notification. Framing is provided by the transport.
    func response(to data: Data) async -> Data? {
        let message: Any
        do {
            message = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            return failure(NSNull(), -32700, "Invalid JSON.")
        }
        guard let request = message as? [String: Any],
              request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
            return failure(NSNull(), -32600, "Expected a JSON-RPC 2.0 request.")
        }
        guard let id = request["id"] else {
            if method == "notifications/initialized", phase == .negotiated { phase = .ready }
            return nil
        }
        guard id is String || (id is NSNumber && CFGetTypeID(id as CFTypeRef) != CFBooleanGetTypeID()) else {
            return failure(NSNull(), -32600, "A request ID must be a string or number.")
        }
        guard request["params"] == nil || request["params"] is [String: Any] else {
            return failure(id, -32602, "Expected an object for params.")
        }
        let params = request["params"] as? [String: Any] ?? [:]
        let metadata = params["_meta"] as? [String: Any]
        let version = metadata?["io.modelcontextprotocol/protocolVersion"] as? String
        if let version {
            guard version == modernVersion else {
                return failure(id, -32022, "Unsupported protocol version.",
                               detail: ["supported": [modernVersion] + legacyVersions, "requested": version])
            }
            guard metadata?["io.modelcontextprotocol/clientCapabilities"] is [String: Any] else {
                return failure(id, -32602, "Missing client capabilities.")
            }
        }
        func finish(_ result: [String: Any]) -> Data? {
            var result = result
            if version != nil { result["resultType"] = "complete" }
            return success(id, result)
        }
        switch method {
        case "server/discover":
            guard version != nil else { return failure(id, -32602, "Supply the MCP protocol version in request metadata.") }
            return finish(["supportedVersions": [modernVersion] + legacyVersions,
                           "capabilities": ["tools": [:]], "instructions": instructions,
                           "_meta": ["io.modelcontextprotocol/serverInfo": serverInfo],
                           "ttlMs": 0, "cacheScope": "private"])
        case "initialize":
            guard version == nil, phase == .new else { return failure(id, -32600, "Unexpected initialization request.") }
            guard let requested = params["protocolVersion"] as? String,
                  params["capabilities"] is [String: Any], params["clientInfo"] is [String: Any] else {
                return failure(id, -32602, "Specify protocolVersion, capabilities and clientInfo.")
            }
            phase = .negotiated
            return success(id, [
                "protocolVersion": legacyVersions.contains(requested) ? requested : legacyVersions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": serverInfo, "instructions": instructions
            ])
        case "ping":
            return finish([:])
        default:
            guard version != nil || phase == .ready else { return failure(id, -32600, "Initialize the session first.") }
        }
        switch method {
        case "tools/list":
            var result: [String: Any] = ["tools": store.tools]
            if version != nil {
                result["ttlMs"] = 0
                result["cacheScope"] = "private"
            }
            return finish(result)
        case "tools/call":
            guard let name = params["name"] as? String,
                  params["arguments"] == nil || params["arguments"] is [String: Any],
                  store.hasCommand(name) else {
                return failure(id, -32602, "Expected an available tool name and an arguments object.")
            }
            do {
                let result = try await store.performAsync(name, params["arguments"] as? [String: Any] ?? [:], source: "assistant")
                let json = try JSONSerialization.data(withJSONObject: result)
                return finish(["structuredContent": result, "content": [
                    ["type": "text", "text": String(decoding: json, as: UTF8.self)]
                ]])
            } catch {
                return finish(["isError": true, "content": [
                    ["type": "text", "text": error.localizedDescription]
                ]])
            }
        default:
            return failure(id, -32601, "Unknown method.")
        }
    }

    private func success(_ id: Any, _ result: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func failure(_ id: Any, _ code: Int, _ message: String, detail: [String: Any]? = nil) -> Data? {
        var error: [String: Any] = ["code": code, "message": message]
        if let detail { error["data"] = detail }
        return try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "error": error])
    }
}
