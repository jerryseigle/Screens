import Foundation

/// People running this Mac from theirs. They see what is live here and their commands run here, through the same
/// command layer as this Mac's own buttons. Only while Let others run this Mac is on, only someone signed in to the
/// same organization with this workspace open, and only commands that run a service.
@MainActor
final class MacVisitors: ObservableObject {
    static let shared = MacVisitors()

    struct Visitor: Identifiable, Equatable {
        /// Their computer's ID.
        let id: String
        let computer: String
        let person: String
        var heard = Date()
        /// They are watching this Mac's cameras.
        var watching = false
    }

    @Published private(set) var visitors: [Visitor] = []

    private weak var store: StudioStore?
    private var timer: Timer?
    private var last: OtherMacReport?
    private var preparing: Task<Void, Never>?
    private var sync: WorkspaceSync { .shared }
    private var account: CloudAccount { .shared }

    private static let quiet: TimeInterval = 30

    func start(store: StudioStore) { self.store = store }

    // MARK: Messages

    func take(_ body: JSONRecord, from id: String, name: String, person: String) {
        guard let store else { return }
        let kind = body["kind"] as? String
        guard account.settings.remoteControl else {
            if kind == "join" || kind == "here" || kind == "do" { sync.send(["kind": "ended", "reason": "\(account.settings.computerName) isn't letting others run it. Someone there can turn it on in Settings › Remote Control."], to: id) }
            return
        }
        if let index = visitors.firstIndex(where: { $0.id == id }) { visitors[index].heard = Date() }
        switch kind {
        case "join":
            if !visitors.contains(where: { $0.id == id }) { visitors.append(Visitor(id: id, computer: name, person: person)) }
            watch()
            if let report = try? (last ?? report(of: store)).packed() { sync.send(["kind": "report", "report": report], to: id) }
            greetAll()
        case "here":
            // It went quiet long enough to be dropped, and is back.
            if !visitors.contains(where: { $0.id == id }) { take(["kind": "join"], from: id, name: name, person: person) } else { greet(id) }
        case "leave":
            remove(id)
        case "do":
            run(body, for: id, in: store)
        case "video":
            guard let index = visitors.firstIndex(where: { $0.id == id }) else { return }
            visitors[index].watching = VideoToVisitors.shared.take(body, from: id) ?? visitors[index].watching
        default: break
        }
    }

    private func greet(_ id: String) {
        sync.send(["kind": "here", "others": visitors.filter { $0.id != id }.map { $0.person.isEmpty ? $0.computer : $0.person }], to: id)
    }

    private func greetAll() { visitors.forEach { greet($0.id) } }

    func gone(_ id: String) { remove(id) }

    private func remove(_ id: String) {
        guard visitors.contains(where: { $0.id == id }) else { return }
        visitors.removeAll { $0.id == id }
        VideoToVisitors.shared.stop(id)
        if visitors.isEmpty { rest() } else { greetAll() }
    }

    /// The connection to the cloud dropped. Everything live here stays.
    func disconnected() {
        for visitor in visitors { VideoToVisitors.shared.stop(visitor.id) }
        visitors = []
        rest()
    }

    /// Someone here stopped it.
    func endAll() {
        for visitor in visitors {
            sync.send(["kind": "ended", "reason": "Someone at \(account.settings.computerName) stopped running it from other Macs. It keeps showing what was up."], to: visitor.id)
        }
        disconnected()
    }

    // MARK: Reporting

    /// Looks several times a second while someone is running this Mac, and sends only when something changed.
    private func watch() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        look()
    }

    private func rest() {
        timer?.invalidate()
        timer = nil
        last = nil
    }

    private func report(of store: StudioStore) -> OtherMacReport { OtherMacReport(of: store, after: last, sharesVideo: account.settings.remoteVideo) }

    private func look() {
        guard let store else { return }
        for visitor in visitors where Date().timeIntervalSince(visitor.heard) > Self.quiet { remove(visitor.id) }
        guard !visitors.isEmpty else { return }
        let now = report(of: store)
        guard now != last, let packed = try? now.packed() else { return }
        last = now
        for visitor in visitors { sync.send(["kind": "report", "report": packed], to: visitor.id) }
    }

    // MARK: Commands

    private func run(_ body: JSONRecord, for id: String, in store: StudioStore) {
        let name = body["name"] as? String ?? "", args = body["args"] as? JSONRecord ?? [:]
        func answer(_ result: Result<JSONRecord, Error>) {
            var reply: JSONRecord = ["kind": "done", "id": body["id"] ?? "", "ok": false]
            switch result {
            case .success(let value):
                reply["ok"] = true
                reply["result"] = JSONSerialization.isValidJSONObject(value) ? value : JSONRecord()
            case .failure(let error): reply["error"] = error.localizedDescription
            }
            sync.send(reply, to: id)
        }
        guard let visitor = visitors.first(where: { $0.id == id }) else { return answer(.failure(StudioError("The connection was lost for a moment. Try again."))) }
        guard ElsewhereCommands.allows(name, args) else { return answer(.failure(StudioError("\(name) can only be used on the Mac itself."))) }
        let before = preparing
        // Commands start in the order they came. One that takes a while, such as a macro, doesn't hold up the next.
        preparing = Task {
            await before?.value
            do {
                // Their latest edits come first, so the slide they took is the one they see.
                if let seq = (body["seq"] as? NSNumber)?.intValue, seq > sync.seq { await sync.sync() }
                if ElsewhereCommands.inService.contains(name), let service = body["service_id"] as? String, service != store.service.id {
                    _ = try ThisMac.$only.withValue(true) { try store.perform("open_library_service", ["service_id": service]) }
                }
            } catch { return answer(.failure(error)) }
            Task {
                do {
                    let result = try await ThisMac.$only.withValue(true) {
                        try await store.performAsync(name, args, source: "remote: \(visitor.person.isEmpty ? visitor.computer : visitor.person)")
                    }
                    answer(.success(result))
                } catch { answer(.failure(error)) }
                look()
            }
        }
    }

    // MARK: State

    var statusRecord: [JSONRecord] {
        visitors.map { ["computer_id": $0.id, "computer": $0.computer, "person": $0.person, "watching_video": $0.watching] }
    }
}
