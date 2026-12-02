import Foundation
import Network

/// Commands to other equipment: text over TCP and UDP, OSC, web requests, RossTalk and Lightkey lighting cues.
/// Each send is quick and reports back whether it reached the device.
@MainActor
enum Outbound {
    static func register(in store: StudioStore) {
        let sent = CommandField.structure([CommandField("ok", "boolean", "The message was sent."), CommandField("detail", "string", "What happened.", required: false)])
        let host = CommandField("host", "string", "Address or name of the device, such as 192.168.1.20 or lights.local.")
        store.registerNativeAsyncTool(name: "send_tcp", description: "Send a line of text to a device over TCP, such as a video switcher or lighting desk.",
                                      inputs: CommandField.structure([host, CommandField("port", "integer", "Port.", min: 1, max: 65535),
                                                                      CommandField("text", "string", "Text to send."),
                                                                      CommandField("line_ending", "string", "Added after the text. Defaults to a carriage return and line feed.", required: false, choices: ["crlf", "lf", "cr", "none"])]),
                                      outputSchema: sent) { args in
            let ending = ["lf": "\n", "cr": "\r", "none": ""][args["line_ending"] as? String ?? ""] ?? "\r\n"
            try await tcp(args["host"] as? String ?? "", port: args["port"] as? Int ?? 0, data: Data(((args["text"] as? String ?? "") + ending).utf8))
            ShowAutomation.shared.log("network", "TCP to \(args["host"] ?? ""): \(args["text"] ?? "")", ok: true)
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "send_udp", description: "Send text to a device in a UDP datagram.",
                                      inputs: CommandField.structure([host, CommandField("port", "integer", "Port.", min: 1, max: 65535), CommandField("text", "string", "Text to send.")]),
                                      outputSchema: sent) { args in
            try await udp(args["host"] as? String ?? "", port: args["port"] as? Int ?? 0, data: Data((args["text"] as? String ?? "").utf8))
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "send_osc", description: "Send an OSC message, such as to Lightkey, QLab, a Behringer or Allen & Heath mixer, or Companion. Arguments that look like whole numbers are sent as integers, decimals as floats, and the rest as text.",
                                      inputs: CommandField.structure([host, CommandField("port", "integer", "Port.", min: 1, max: 65535),
                                                                      CommandField("address", "string", "OSC address, starting with /."),
                                                                      CommandField("arguments", "array", "Values to send.", required: false, items: [:])]),
                                      outputSchema: sent) { args in
            let address = args["address"] as? String ?? ""
            guard address.hasPrefix("/") else { throw StudioError("An OSC address starts with /.") }
            try await udp(args["host"] as? String ?? "", port: args["port"] as? Int ?? 0, data: OSC.message(address, arguments: args["arguments"] as? [Any] ?? []))
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "send_http", description: "Make a web request, such as triggering a Companion button or a smart-home scene. The response status is returned.",
                                      inputs: CommandField.structure([CommandField("url", "string", "Full address starting with http:// or https://."),
                                                                      CommandField("method", "string", "GET, POST, PUT or DELETE. Defaults to GET.", required: false, choices: ["GET", "POST", "PUT", "DELETE"]),
                                                                      CommandField("body", "string", "Text sent with POST or PUT.", required: false),
                                                                      CommandField("content_type", "string", "Type of the body. Defaults to application/json.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("ok", "boolean", "The device answered with success."), CommandField("status", "integer", "HTTP status.")])) { args in
            guard let url = URL(string: args["url"] as? String ?? ""), ["http", "https"].contains(url.scheme ?? "") else { throw StudioError("Give a web address starting with http:// or https://.") }
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.httpMethod = args["method"] as? String ?? "GET"
            if let body = args["body"] as? String {
                request.httpBody = Data(body.utf8)
                request.setValue(args["content_type"] as? String ?? "application/json", forHTTPHeaderField: "Content-Type")
            }
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            ShowAutomation.shared.log("network", "\(request.httpMethod ?? "GET") \(url.host ?? "") answered \(status)", ok: (200..<300).contains(status))
            return ["ok": (200..<300).contains(status), "status": status]
        }
        store.registerNativeAsyncTool(name: "send_rosstalk", description: "Send a RossTalk command to a Ross switcher or DashBoard, such as GPI 3 or CC 2:14.",
                                      inputs: CommandField.structure([host, CommandField("port", "integer", "Port. Defaults to 7788.", required: false, min: 1, max: 65535),
                                                                      CommandField("command", "string", "RossTalk command, such as GPI 3 or CC 2:14.")]),
                                      outputSchema: sent) { args in
            try await tcp(args["host"] as? String ?? "", port: args["port"] as? Int ?? 7788, data: Data(((args["command"] as? String ?? "") + "\r\n").utf8))
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "send_lightkey_cue", description: "Put a Lightkey cue live by its page and cue names, as a slide or macro step. Lightkey must have OSC turned on; set_lightkey sets its address.",
                                      inputs: CommandField.structure([CommandField("page", "string", "Lightkey page name."), CommandField("cue", "string", "Cue name on that page."),
                                                                      CommandField("action", "string", "activate puts it live; deactivate takes it down; toggle switches it.", required: false, choices: ["activate", "deactivate", "toggle"])]),
                                      outputSchema: sent) { [weak store] args in
            let control = store?.showSetup.control ?? ControlSetup()
            func part(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? text }
            let address = "/live/" + part(args["page"] as? String ?? "") + "/cue/" + part(args["cue"] as? String ?? "") + "/" + (args["action"] as? String ?? "activate")
            try await udp(control.lightkeyHost, port: control.lightkeyPort, data: OSC.message(address, arguments: []))
            return ["ok": true, "detail": address]
        }
    }

    static func tcp(_ host: String, port: Int, data: Data) async throws {
        guard !host.isEmpty, let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port.rawValue > 0 else { throw StudioError("Give the device's address and port.") }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        defer { connection.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data, completion: .contentProcessed { error in
                        once.run { if let error { continuation.resume(throwing: error) } else { continuation.resume() } }
                    })
                case .failed(let error), .waiting(let error): once.run { continuation.resume(throwing: StudioError("\(host) did not answer: \(error.localizedDescription)")) }
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.run { continuation.resume(throwing: StudioError("\(host) did not answer within 5 seconds.")) } }
        }
    }

    static func udp(_ host: String, port: Int, data: Data) async throws {
        guard !host.isEmpty, let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port.rawValue > 0 else { throw StudioError("Give the device's address and port.") }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        defer { connection.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data, completion: .contentProcessed { error in
                        once.run { if let error { continuation.resume(throwing: error) } else { continuation.resume() } }
                    })
                case .failed(let error): once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.run { continuation.resume(throwing: StudioError("Could not reach \(host).")) } }
        }
    }
}

