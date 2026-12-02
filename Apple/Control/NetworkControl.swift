import Foundation
import Network

/// Listens for control over the network: text commands on TCP and UDP, OSC, HTTP, RossTalk, the
/// presentation API and playback apps. Only this Mac may connect unless the operator allows other computers,
/// and then only from the listed addresses. A refused computer never reaches a command.
@MainActor
final class NetworkControl: ObservableObject {
    static let shared = NetworkControl()

    @Published private(set) var status: [String: String] = [:]
    private var listeners: [String: NWListener] = [:]
    private var running: [String: NetworkControl.Port] = [:]
    private var connections: [String: [NWConnection]] = [:]
    private weak var store: StudioStore?

    struct Port: Equatable { var number: Int; var udp: Bool }

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeTool(name: "get_control_status", description: "Read which control ports are listening, any port that could not open, this Mac's network addresses, and the text commands Screens understands.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("services", "object", "Each service and its state, such as Listening on 7720."),
                                    CommandField("addresses", "array", "This Mac's network addresses.", items: ["type": "string"]),
                                    CommandField("text_commands", "string", "Text commands other equipment can send.")
                                 ]), readOnly: true) { [self] _ in
            ["services": status, "addresses": Self.localAddresses(), "text_commands": TextCommands.help]
        }
    }

    /// Opens, closes and moves listeners to match the settings. Safe to call on every change.
    func apply(_ setup: ShowSetup) {
        let network = setup.control.network
        var wanted: [String: Port] = [:]
        if network.tcpEnabled { wanted["TCP"] = Port(number: network.tcpPort, udp: false) }
        if network.udpEnabled { wanted["UDP"] = Port(number: network.udpPort, udp: true) }
        if network.oscEnabled { wanted["OSC"] = Port(number: network.oscPort, udp: true) }
        if network.httpEnabled { wanted["HTTP"] = Port(number: network.httpPort, udp: false) }
        if network.rossTalkEnabled { wanted["RossTalk"] = Port(number: network.rossTalkPort, udp: false) }
        if network.apiEnabled { wanted["Presentation API"] = Port(number: network.apiPort, udp: false) }
        if setup.band.playbackEnabled { wanted["Playback sync"] = Port(number: setup.band.playbackPort, udp: false) }
        for (name, port) in running where wanted[name] != port { stop(name) }
        for (name, port) in wanted where running[name] != port { start(name, port: port) }
        for name in ["TCP", "UDP", "OSC", "HTTP", "RossTalk", "Presentation API", "Playback sync"] where wanted[name] == nil { status[name] = "Off" }
        // Tightening who may connect closes connections the new setting refuses.
        for (name, list) in connections {
            for connection in list where !allows(connection.endpoint, network) { connection.cancel(); connections[name]?.removeAll { $0 === connection } }
        }
    }

    private func stop(_ name: String) {
        listeners[name]?.cancel()
        listeners[name] = nil
        running[name] = nil
        connections[name]?.forEach { $0.cancel() }
        connections[name] = nil
    }

    private func start(_ name: String, port: Port) {
        guard let number = NWEndpoint.Port(rawValue: UInt16(port.number)) else { status[name] = "Port \(port.number) is not valid"; return }
        let parameters: NWParameters = port.udp ? .udp : .tcp
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters, on: number)
            if name == "Playback sync" { listener.service = NWListener.Service(name: "Screens", type: "_screens-sync._tcp") }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready: self?.status[name] = "Listening on \(port.number)"
                    case .failed(let error): self?.status[name] = "Port \(port.number) could not open: \(error.localizedDescription)"; self?.stop(name)
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection, service: name) }
            }
            listener.start(queue: .main)
            listeners[name] = listener
            running[name] = port
        } catch {
            status[name] = "Port \(port.number) could not open: \(error.localizedDescription)"
        }
    }

    /// This Mac always passes. Other computers pass only when allowed, and only from listed addresses when there is a list.
    func allows(_ endpoint: NWEndpoint, _ network: NetworkControlSetup? = nil) -> Bool {
        let network = network ?? store?.showSetup.control.network ?? NetworkControlSetup()
        guard case let .hostPort(host, _) = endpoint else { return false }
        var address = "\(host)"
        if let percent = address.firstIndex(of: "%") { address = String(address[..<percent]) }
        if address.hasPrefix("::ffff:") { address = String(address.dropFirst(7)) }
        if address == "127.0.0.1" || address == "::1" || address == "localhost" || Self.localAddresses().contains(address) { return true }
        guard network.allowOtherComputers else { return false }
        return network.allowedAddresses.isEmpty || network.allowedAddresses.contains(address)
    }

    private func accept(_ connection: NWConnection, service: String) {
        guard allows(connection.endpoint) else {
            connection.cancel()
            ShowAutomation.shared.log(service, "Refused \(connection.endpoint): control from other computers is off or not allowed for this address.", ok: false)
            return
        }
        connections[service, default: []].append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            if case .cancelled = state, let connection { Task { @MainActor in self?.connections[service]?.removeAll { $0 === connection } } }
            if case .failed = state { connection?.cancel() }
        }
        connection.start(queue: .main)
        switch service {
        case "UDP", "OSC": receiveDatagram(connection, service: service)
        case "HTTP": HTTPControl.serve(connection, api: false)
        case "Presentation API": HTTPControl.serve(connection, api: true)
        case "Playback sync": BandFollowing.shared.serve(connection)
        default: receiveLines(connection, service: service, buffer: Data())
        }
    }

    private func receiveLines(_ connection: NWConnection, service: String, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            Task { @MainActor in
                var pending = buffer + (data ?? Data())
                guard pending.count < 65_536 else { connection.cancel(); return }
                while let end = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                    let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    pending = Data(pending[pending.index(after: end)...])
                    guard !line.isEmpty else { continue }
                    let reply = await self?.handleLine(line, service: service) ?? "ERR"
                    connection.send(content: Data((reply + "\r\n").utf8), completion: .idempotent)
                }
                if complete || error != nil { connection.cancel(); return }
                self?.receiveLines(connection, service: service, buffer: pending)
            }
        }
    }

    private func handleLine(_ line: String, service: String) async -> String {
        if service == "RossTalk" {
            let words = line.uppercased().split(whereSeparator: { $0 == " " || $0 == ":" || $0 == "," })
            if words.first == "GPI", words.count >= 2, let number = Int(words[1]) {
                return ControlInbox.shared.receive(ControlTrigger(kind: .rossTalkGPI, number: number), source: "RossTalk").map { "OK " + $0 } ?? "OK no mapping"
            }
            if words.first == "CC", words.count >= 3, let bank = Int(words[1]), let number = Int(words[2]) {
                return ControlInbox.shared.receive(ControlTrigger(kind: .rossTalkCC, number: number, value: bank), source: "RossTalk").map { "OK " + $0 } ?? "OK no mapping"
            }
        }
        do { return "OK " + (try await ControlInbox.shared.handleText(line, source: service)) }
        catch { return "ERR " + error.localizedDescription }
    }

    private func receiveDatagram(_ connection: NWConnection, service: String) {
        connection.receiveMessage { [weak self] data, _, _, error in
            Task { @MainActor in
                if let data, !data.isEmpty, data.count < 65_536 {
                    if service == "OSC" {
                        for message in OSC.parse(data) { await self?.handleOSC(message.address, message.arguments) }
                    } else {
                        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                            _ = await self?.handleLine(String(line), service: service)
                        }
                    }
                }
                if error == nil { self?.receiveDatagram(connection, service: service) }
            }
        }
    }

    /// An OSC address that a mapping names runs it; otherwise /look/Worship reads as "look Worship" and /next as "next".
    private func handleOSC(_ address: String, _ arguments: [Any]) async {
        // A button's release (0 or false) does nothing.
        if let first = arguments.first, (first as? Int) == 0 || (first as? Bool) == false || (first as? Double) == 0 { return }
        if ControlInbox.shared.receive(ControlTrigger(kind: .osc, text: address), source: "OSC") != nil { return }
        var words = address.split(separator: "/").map { String($0).replacingOccurrences(of: "_", with: " ") }
        words += arguments.compactMap { ($0 as? String) ?? ($0 as? Int).map(String.init) }
        let text = words.joined(separator: " ")
        do { _ = try await ControlInbox.shared.handleText(text, source: "OSC") }
        catch { ShowAutomation.shared.log("OSC", address + " " + error.localizedDescription, ok: false) }
    }

    static func localAddresses() -> [String] {
        var result: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) || address.pointee.sa_family == UInt8(AF_INET6) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                var text = String(cString: host)
                if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
                if !text.hasPrefix("fe80"), text != "127.0.0.1", text != "::1" { result.append(text) }
            }
        }
        return result
    }
}

