#if os(macOS)
import Darwin
import Foundation

/// A same-user Unix socket, served only while the operator enables local control.
@MainActor
final class LocalAssistantSocket {
    static let defaultDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("screens-mcp", isDirectory: true)
    private let directory: URL
    var endpoint: URL { directory.appendingPathComponent("control.sock") }

    private struct Client {
        let fd: Int32
        let session: AssistantSession
        var request: Task<Void, Never>?
    }

    private let store: StudioStore
    private let clientCountChanged: (Int) -> Void
    private var clients: [UUID: Client] = [:]
    @TaskLocal private static var requestingClient: UUID?
    private var listener: DispatchSourceRead?
    private var lockFile: Int32 = -1

    init(store: StudioStore, directory: URL? = nil, clientCountChanged: @escaping (Int) -> Void) {
        self.store = store
        self.directory = directory ?? Self.defaultDirectory
        self.clientCountChanged = clientCountChanged
    }

    func start() throws {
        let path = directory.path
        guard mkdir(path, 0o700) == 0 || errno == EEXIST else { throw systemError() }
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid(), (info.st_mode & 0o077) == 0 else {
            throw SocketError("The local connection folder must be private to this Mac user.")
        }
        let lock = open(directory.appendingPathComponent("listener.lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw systemError() }
        var completed = false
        defer { if !completed { close(lock) } }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw SocketError("Another copy of Screens owns the assistant connection.")
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw systemError() }
        defer { if !completed { close(fd) } }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw systemError() }

        let endpoint = self.endpoint.path
        let addressBytes = Array(endpoint.utf8CString)
        var address = sockaddr_un()
        guard addressBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw SocketError("The system's temporary folder path is too long for a local connection.")
        }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: addressBytes.map { UInt8(bitPattern: $0) }) }
        if lstat(endpoint, &info) == 0 {
            guard info.st_uid == geteuid(), (info.st_mode & S_IFMT) == S_IFSOCK else {
                throw SocketError("Another file already exists at the assistant socket path.")
            }
            guard unlink(endpoint) == 0 else { throw systemError() }
        } else if errno != ENOENT { throw systemError() }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else { throw systemError() }
        defer { if !completed { unlink(endpoint) } }
        guard chmod(endpoint, 0o600) == 0, listen(fd, 8) == 0 else { throw systemError() }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.acceptClients(on: fd) }
        source.setCancelHandler { close(fd) }
        listener = source
        lockFile = lock
        completed = true
        source.resume()
    }

    func stop() {
        guard listener != nil else { return }
        listener?.cancel()
        listener = nil
        // The caller that revoked access receives its final reply, then its worker closes.
        for (id, client) in clients where id != Self.requestingClient {
            client.request?.cancel()
            shutdown(client.fd, SHUT_RDWR)
        }
        clients.removeAll()
        clientCountChanged(0)
        unlink(endpoint.path)
        close(lockFile)
        lockFile = -1
    }

    private func acceptClients(on fd: Int32) {
        while listener != nil {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            var user = uid_t()
            var group = gid_t()
            guard clients.count < 8, getpeereid(client, &user, &group) == 0, user == geteuid() else {
                close(client)
                continue
            }
            var yes: Int32 = 1
            guard setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  fcntl(client, F_SETFL, 0) == 0 else { close(client); continue }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            let id = UUID()
            clients[id] = Client(fd: client, session: AssistantSession(store: store))
            clientCountChanged(clients.count)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                Self.serve(client) { line in
                    let reply = PendingReply()
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let session = self.clients[id]?.session else { reply.finish(nil, close: true); return }
                        self.clients[id]?.request = Task { @MainActor [weak self] in
                            let answer = await Self.$requestingClient.withValue(id) {
                                Task.isCancelled ? nil : await session.response(to: line)
                            }
                            self?.clients[id]?.request = nil
                            reply.finish(Task.isCancelled ? nil : answer, close: self?.clients[id] == nil)
                        }
                    }
                    return reply.wait()
                }
                DispatchQueue.main.async {
                    if let self, self.clients.removeValue(forKey: id) != nil {
                        self.clientCountChanged(self.clients.count)
                    }
                    close(client)
                }
            }
        }
    }

    private nonisolated static func serve(_ fd: Int32, reply: (Data) -> (bytes: Data?, close: Bool)) {
        var chunk = [UInt8](repeating: 0, count: 8192)
        var line = Data()
        // A full-size video must fit even when its Base64 slashes are escaped by the client's JSON encoder.
        let encodedMovieBytes = (MediaAsset.maximumMovieBytes + 2) / 3 * 4
        let maxRequestBytes = 2 * encodedMovieBytes + 1024 * 1024
        while true {
            let received = recv(fd, &chunk, chunk.count, 0)
            if received < 0 && errno == EINTR { continue }
            guard received > 0 else { return }
            var bytes = chunk.prefix(received)
            while !bytes.isEmpty {
                let end = bytes.firstIndex(of: 10) ?? bytes.endIndex
                guard line.count + end - bytes.startIndex <= maxRequestBytes else {
                    let rejection = #"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"This request is too large. Reconnect and import one media file at a time, or open the service document in Screens."}}"#
                    _ = writeLine(Data(rejection.utf8), to: fd)
                    return
                }
                line.append(contentsOf: bytes[..<end])
                guard end < bytes.endIndex else { break }
                let result = reply(line)
                if let response = result.bytes, !writeLine(response, to: fd) { return }
                if result.close { return }
                line.removeAll(keepingCapacity: line.count <= chunk.count)
                bytes = bytes[(end + 1)...]
            }
        }
    }

    private nonisolated static func writeLine(_ data: Data, to fd: Int32) -> Bool {
        var frame = data
        frame.append(10)
        return frame.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let sent = send(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, 0)
                if sent < 0 && errno == EINTR { continue }
                guard sent > 0 else { return false }
                offset += sent
            }
            return true
        }
    }

    private func systemError() -> Error {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// Only the socket's private background worker waits. Asynchronous tools yield on the main actor.
private final class PendingReply: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private var result: (bytes: Data?, close: Bool) = (nil, false)

    func finish(_ bytes: Data?, close: Bool) {
        result = (bytes, close)
        ready.signal()
    }

    func wait() -> (bytes: Data?, close: Bool) {
        ready.wait()
        return result
    }
}

private struct SocketError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}
#endif
