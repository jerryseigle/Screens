import Combine
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Lets chatbots run Screens on this computer from anywhere, through Screens Cloud. The person adds one address to
/// their chatbot and signs in on the website. While the switch in Settings › AI is on, this computer keeps a line open
/// to Screens Cloud, which passes each request down it word for word. AssistantSession answers it, as it answers a
/// chatbot on this Mac, so both can do exactly the same things.
@MainActor
final class CloudAssistants: ObservableObject {
    static let shared = CloudAssistants()

    enum Line: String { case off, signedOut = "signed_out", connecting, ready }
    /// A chatbot that ran something here lately.
    struct Assistant: Identifiable, Equatable { let id: String; let name: String; let person: String; var last: Date }

    @Published private(set) var isEnabled = false
    @Published private(set) var line = Line.off
    /// Chatbots running this computer now: each stays listed for two minutes after its last command.
    @Published private(set) var assistants: [Assistant] = []
    @Published private(set) var addressCopied = false

    /// What a person gives their chatbot.
    static let address = CloudAccount.address + "/mcp"

    private weak var store: StudioStore?
    private var socket: URLSessionWebSocketTask?
    private var waiting: Task<Void, Never>?
    private var tries = 0
    private var answering = 0
    private var parts: [String: (text: [String], name: String, person: String, assistant: String)] = [:]
    private var watching: Set<AnyCancellable> = []
    private let preference = "screens.allowCloudAssistants"
    /// How many bytes of an answer go in one message.
    private static let piece = 400_000
    private static let listed: TimeInterval = 120

    private var account: CloudAccount { .shared }

    func start(store: StudioStore) {
        self.store = store
        isEnabled = ScreensPreferences.current.bool(forKey: preference)
        // Signing in, signing out or moving to another organization each needs a new line.
        account.$settings.map(\.churchID).removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconnect() }.store(in: &watching)
        #if os(iOS)
        // iPadOS ends connections while Screens is in the background.
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.reconnect() }.store(in: &watching)
        #endif
    }

    func setEnabled(_ enabled: Bool) throws {
        guard !enabled || account.isSignedIn else { throw StudioError("Sign in to Screens Cloud first, in Settings › Cloud.") }
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        ScreensPreferences.current.set(enabled, forKey: preference)
        if enabled { reconnect(); return }
        assistants = []
        addressCopied = false
        waiting?.cancel()
        line = .off
        // A chatbot that turned this off gets its answer first. Nothing new is taken in the meantime.
        Task {
            for _ in 0..<20 where answering > 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !isEnabled else { return }
            hangUp()
            _ = try? await account.call("PUT", "assistant", body: ["on": false])
        }
    }

    // MARK: The line

    private func hangUp() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        parts = [:]
    }

    private func reconnect() {
        waiting?.cancel()
        hangUp()
        tries = 0
        connect()
    }

    private func connect() {
        guard isEnabled else { line = .off; return }
        guard account.isSignedIn, var request = try? account.request("GET", "assistant/line", timeout: 60),
              var address = request.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else { line = .signedOut; return }
        address.scheme = address.scheme == "http" ? "ws" : "wss"
        request.url = address.url
        let task = URLSession.shared.webSocketTask(with: request)
        task.maximumMessageSize = 16 * 1024 * 1024
        socket = task
        line = .connecting
        task.resume()
        receive(task)
        // The first answer says the line is open, and the ones after it that it still is.
        waiting = Task { [weak self] in
            while !Task.isCancelled {
                task.send(.string("ping")) { _ in }
                self?.answered = false
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled, let self, self.socket === task else { return }
                self.forgetQuiet()
                if !self.answered { self.lost(task); return }
            }
        }
    }

    private var answered = false

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.socket === task else { return }
                switch result {
                case .success(let message):
                    self.answered = true
                    if self.line != .ready { self.line = .ready }
                    self.tries = 0
                    if case .string(let text) = message, text != "pong" { self.take(text, on: task) }
                    self.receive(task)
                case .failure: self.lost(task)
                }
            }
        }
    }

    private func lost(_ task: URLSessionWebSocketTask) {
        guard socket === task else { return }
        let refused = (task.response as? HTTPURLResponse)?.statusCode == 401 || task.closeCode.rawValue == 4001
        hangUp()
        waiting?.cancel()
        guard isEnabled else { line = .off; return }
        line = .connecting
        tries += 1
        let seconds = [1, 3, 10, 20, 30][min(tries - 1, 4)]
        waiting = Task { [weak self] in
            // Signed out on the website, perhaps. Asking says so, and signs this computer out if it was.
            if refused { try? await self?.account.refresh() }
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    // MARK: Requests

    /// Takes in one piece of a request, and answers once all of it is here.
    private func take(_ text: String, on task: URLSessionWebSocketTask) {
        guard isEnabled, let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSONRecord, message["type"] as? String == "ask",
              let id = message["id"] as? String, let piece = message["text"] as? String else { return }
        var request = parts[id] ?? ([], message["name"] as? String ?? "A chatbot", message["person"] as? String ?? "", message["assistant"] as? String ?? "")
        request.text.append(piece)
        guard request.text.count >= (message["of"] as? NSNumber)?.intValue ?? 1 else { parts[id] = request; return }
        parts[id] = nil
        let body = Data(request.text.joined().utf8)
        Task { await answer(body, id: id, from: request.assistant, name: request.name, person: request.person, on: task) }
    }

    private func answer(_ body: Data, id: String, from assistant: String, name: String, person: String, on task: URLSessionWebSocketTask) async {
        guard let store else { return }
        answering += 1
        defer { answering -= 1 }
        if let request = try? JSONSerialization.jsonObject(with: body) as? JSONRecord, request["method"] as? String == "tools/call" { note(assistant, name, person) }
        // Screens Cloud already said hello to the chatbot, so each request stands on its own.
        guard let reply = await AssistantSession(store: store, greeted: true).response(to: body) else { return }
        let pieces = Self.split(reply)
        for (part, text) in pieces.enumerated() {
            guard let data = try? JSONSerialization.data(withJSONObject: ["type": "answer", "id": id, "part": part, "of": pieces.count, "text": text] as JSONRecord) else { return }
            try? await task.send(.string(String(decoding: data, as: UTF8.self)))
        }
    }

    /// Splits text into pieces without ever cutting a character in two.
    static func split(_ data: Data) -> [String] {
        var pieces: [String] = [], start = data.startIndex
        repeat {
            var end = min(start + piece, data.endIndex)
            while end < data.endIndex, data[end] & 0xC0 == 0x80 { end -= 1 }
            pieces.append(String(decoding: data[start..<end], as: UTF8.self))
            start = end
        } while start < data.endIndex
        return pieces
    }

    private func note(_ id: String, _ name: String, _ person: String) {
        guard isEnabled else { return }
        let isNew = !assistants.contains { $0.id == id }
        // Moving the time on every command would redraw the panel for nothing.
        if let index = assistants.firstIndex(where: { $0.id == id }) {
            if Date().timeIntervalSince(assistants[index].last) > 5 { assistants[index].last = Date() }
        } else { assistants.append(Assistant(id: id, name: name, person: person, last: Date())) }
        if isNew { forgetQuiet() }
    }

    private func forgetQuiet() {
        let now = assistants.filter { Date().timeIntervalSince($0.last) < Self.listed }
        if now != assistants { assistants = now }
    }

    // MARK: Commands

    func copyAddress() throws {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(Self.address, forType: .string) else { throw StudioError("The clipboard could not be updated.") }
        #else
        UIPasteboard.general.string = Self.address
        #endif
        addressCopied = true
    }

    var statusRecord: JSONRecord {
        ["enabled": isEnabled, "state": line.rawValue, "address": Self.address, "address_copied": addressCopied,
         "running": assistants.map { ["name": $0.name, "person": $0.person, "last_command": ISO8601DateFormatter().string(from: $0.last)] as JSONRecord }]
    }

    func register(in store: StudioStore) {
        let none = CommandField.structure([])
        let status = CommandField.structure([
            CommandField("enabled", "boolean", "Chatbots may run this computer from the cloud."),
            CommandField("state", "string", "off, signed_out until someone signs in to Screens Cloud here, connecting, or ready.", choices: ["off", "signed_out", "connecting", "ready"]),
            CommandField("address", "string", "What a person adds to their chatbot as a custom connector."),
            CommandField("address_copied", "boolean", "The address was copied since this was turned on."),
            CommandField("running", "array", "Chatbots that ran something here in the last two minutes, as the Display panel shows.", items: CommandField.structure([
                CommandField("name", "string", "What the chatbot calls itself."), CommandField("person", "string", "Who connected it."),
                CommandField("last_command", "string", "When it last ran something, within a few seconds.")])),
        ])
        store.registerNativeTool(name: "get_cloud_assistants", description: "Read whether chatbots may run this computer from the cloud, whether its line to Screens Cloud is open, the address a chatbot needs, and which chatbots are running it now, as Settings › AI and the Display panel show.",
                                 inputs: none, outputSchema: status, readOnly: true) { [self] _ in statusRecord }
        store.registerNativeTool(name: "set_cloud_assistant_control", description: "Let chatbots run Screens on this computer from anywhere through Screens Cloud, doing everything a chatbot on this Mac can. Only chatbots connected by this computer's own person or an owner of the organization. Off until the operator turns it on. It is the Let AI run this Mac from the cloud switch in Settings › AI, and Stop in the Display panel turns it off. What is live stays up.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Let chatbots run this computer from the cloud.")]), outputSchema: status) { [self] args in
            try setEnabled(args["enabled"] as? Bool == true)
            return statusRecord
        }
        store.registerNativeTool(name: "copy_cloud_assistant_address", description: "Copy the address a chatbot needs to run Screens from the cloud, as Copy Address in Settings › AI does.",
                                 inputs: none, outputSchema: PresentationCommands.ack) { [self] _ in
            try copyAddress()
            return ["ok": true]
        }
    }
}
