#if os(macOS)
import Combine
import Foundation
import Network

@MainActor
final class WebRemoteServer: ObservableObject {
    static let shared = WebRemoteServer()

    @Published private(set) var status = "Starting"
    @Published private(set) var urls: [URL] = []

    typealias Handler = @MainActor (WebRemoteRequest) -> WebRemoteResponse
    private var handler: Handler?
    private var listener: NWListener?
    private var port: UInt16?
    private var addresses = WebRemoteAddresses()
    private var monitor: NWPathMonitor?
    private var retry: Task<Void, Never>?
    private var connections: [UUID: WebRemoteConnection] = [:]
    private var files: [String: WebRemoteResponse] = [:]
    private let preferredPort: NWEndpoint.Port = 8765

    func start(handler: @escaping Handler) {
        guard self.handler == nil else { return }
        self.handler = handler
        let filesToLoad = [("index.html", "text/html; charset=utf-8"), ("remote.css", "text/css; charset=utf-8"),
                           ("remote.js", "text/javascript; charset=utf-8")]
        for (name, type) in filesToLoad {
            guard let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Site"),
                  let data = try? Data(contentsOf: url) else {
                status = "Missing web remote file: \(name)"
                self.handler = nil
                return
            }
            files["/" + name] = WebRemoteResponse(contentType: type, body: data, cacheControl: "no-cache")
        }
        files["/"] = files["/index.html"]
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.updateAddresses() }
        }
        monitor.start(queue: .main)
        listen(on: preferredPort)
    }

    func stop() {
        handler = nil
        retry?.cancel()
        retry = nil
        listener?.cancel()
        listener = nil
        monitor?.cancel()
        monitor = nil
        for connection in Array(connections.values) { connection.close() }
        port = nil
        urls = []
        status = "Stopped"
    }

    private func listen(on requestedPort: NWEndpoint.Port) {
        do {
            let candidate = try NWListener(using: .tcp, on: requestedPort)
            listener = candidate
            candidate.newConnectionHandler = { [weak self, weak candidate] connection in
                Task { @MainActor in
                    guard let self, let candidate, self.listener === candidate else { connection.cancel(); return }
                    self.accept(connection)
                }
            }
            candidate.stateUpdateHandler = { [weak self, weak candidate] state in
                Task { @MainActor in
                    guard let self, let candidate, self.listener === candidate else { return }
                    switch state {
                    case .ready:
                        self.port = candidate.port?.rawValue
                        self.updateAddresses()
                        self.status = "Ready"
                    case .waiting(let error):
                        self.port = nil
                        self.urls = []
                        self.status = "Waiting for network: \(error.localizedDescription)"
                    case .failed(let error):
                        self.failed(error, on: requestedPort)
                    default: break
                    }
                }
            }
            candidate.start(queue: .main)
        } catch {
            failed(error, on: requestedPort)
        }
    }

    private func failed(_ error: Error, on requestedPort: NWEndpoint.Port) {
        listener?.cancel()
        listener = nil
        port = nil
        urls = []
        if requestedPort == preferredPort, let nwError = error as? NWError,
           case .posix(.EADDRINUSE) = nwError {
            listen(on: .any)
            return
        }
        status = "Waiting to retry: \(error.localizedDescription)"
        retry?.cancel()
        retry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.handler != nil else { return }
            self.listen(on: self.preferredPort)
        }
    }

    private func updateAddresses() {
        addresses = WebRemoteAddresses()
        if let port { urls = addresses.urls(port: port) }
    }

    private func accept(_ connection: NWConnection) {
        guard addresses.accepts(peer: connection.endpoint), connections.count < 64 else {
            connection.cancel()
            return
        }
        let id = UUID()
        let session = WebRemoteConnection(connection: connection, handler: { [weak self] request in
            self?.respond(to: request) ?? .error(503, "The remote is restarting.")
        }, onClose: { [weak self] in self?.connections.removeValue(forKey: id) })
        connections[id] = session
        session.start()
    }

    private func respond(to request: WebRemoteRequest) -> WebRemoteResponse {
        guard let port, let handler else { return .error(503, "The remote is starting.") }
        guard let host = request.headers["host"], addresses.accepts(authority: host, port: port) else {
            return .error(403, "Use the local address shown in Screens.")
        }
        let isClient = request.path == "/api/client"
        switch request.method {
        case "GET":
            guard request.body.isEmpty else { return .error(400, "Invalid request body.") }
            if let file = files[request.path] { return file }
            guard request.path == "/api/state" || request.path.hasPrefix("/api/thumbnail/") || isClient else {
                return .error(404, "Page not found.")
            }
        case "POST":
            guard request.path == "/api/take" || isClient else { return .error(404, "Action not found.") }
            guard request.headers["origin"]?.lowercased() == "http://" + host.lowercased(),
                  request.headers["sec-fetch-site"].map({ $0 == "same-origin" }) ?? true else {
                return .error(403, "Send actions from the Screens remote.")
            }
            let type = request.headers["content-type"]?.split(separator: ";").first
            guard type?.trimmingCharacters(in: .whitespaces).lowercased() == "application/json" else {
                return .error(415, "Send a JSON request.")
            }
        default:
            return .error(405, "Method not supported.")
        }
        if isClient, request.clientId == nil { return .error(400, "Missing browser ID.") }
        return handler(request)
    }
}

@MainActor
private final class WebRemoteConnection {
    let connection: NWConnection
    let handler: WebRemoteServer.Handler
    let onClose: () -> Void
    private var bytes = Data()
    private var closed = false
    private var deadline: Task<Void, Never>?

    init(connection: NWConnection, handler: @escaping WebRemoteServer.Handler, onClose: @escaping () -> Void) {
        self.connection = connection
        self.handler = handler
        self.onClose = onClose
    }

    func start() {
        deadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { self?.close() }
        }
        connection.start(queue: .main)
        receive()
    }

    func close() {
        guard !closed else { return }
        closed = true
        deadline?.cancel()
        connection.cancel()
        onClose()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, !self.closed else { return }
                guard error == nil else { self.close(); return }
                if let data { self.bytes.append(data) }
                let response: WebRemoteResponse
                switch WebRemoteRequest.parse(self.bytes) {
                case .ready(let request): response = self.handler(request)
                case .tooLarge: response = .error(413, "Request is too large.")
                case .invalid: response = .error(400, "Invalid request.")
                case .incomplete:
                    if complete { self.close() } else { self.receive() }
                    return
                }
                self.connection.send(content: response.wireData, completion: .contentProcessed { [weak self] _ in
                    Task { @MainActor in self?.close() }
                })
            }
        }
    }
}
#endif
