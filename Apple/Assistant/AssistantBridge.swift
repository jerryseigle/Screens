import SwiftUI

@MainActor
final class AssistantBridge: ObservableObject {
    static let shared = AssistantBridge()

    @Published private(set) var isEnabled = false
    @Published private(set) var clientCount = 0
    @Published private(set) var problem: String?
    @Published var launchMessage: String?
    @Published var configurationCopied = false
    #if os(macOS)
    private var socket: LocalAssistantSocket?
    private weak var store: StudioStore?
    private let preference = "screens.allowLocalAssistants"
    /// Where the connection is kept. Only the checks use another folder, so they leave an open Screens alone.
    private let directory: URL

    init(directory: URL = LocalAssistantSocket.defaultDirectory) { self.directory = directory }
    #endif

    /// Why direct control can't be turned on here. Chatbot apps connect to a program on the same computer, and no
    /// chatbot app on iPad can, so direct control is on the Mac.
    static let unavailableHere: String? = {
        #if os(macOS)
        nil
        #else
        "Chatbots connect to Screens directly on a Mac. On iPad, Ask AI opens your chat app."
        #endif
    }()

    func start(store: StudioStore) {
        #if os(macOS)
        guard self.store !== store else { return }
        socket?.stop()
        socket = nil
        isEnabled = false
        self.store = store
        if ScreensPreferences.current.bool(forKey: preference) { setEnabled(true) }
        #endif
    }

    #if os(iOS)
    func setEnabled(_ enabled: Bool) {
        problem = enabled ? Self.unavailableHere : nil
        isEnabled = false
    }

    var clientConfiguration: String { "" }
    #endif

    #if os(macOS)
    func setEnabled(_ enabled: Bool) {
        problem = nil
        guard let store else { return }
        if enabled, socket == nil {
            let endpoint = LocalAssistantSocket(store: store, directory: directory) { [weak self] count in self?.clientCount = count }
            do {
                try endpoint.start()
                socket = endpoint
                isEnabled = true
            } catch {
                problem = error.localizedDescription
                isEnabled = false
            }
        } else if !enabled {
            socket?.stop()
            socket = nil
            isEnabled = false
            configurationCopied = false
        }
        // What the operator chose is saved, even when it can't work right now. A second copy of Screens can't have the
        // connection the first one holds, and both read this setting, so saving that failure would turn it off for both.
        ScreensPreferences.current.set(enabled, forKey: preference)
    }

    var clientConfiguration: String {
        guard let socket else { return "" }
        let config: [String: Any] = ["mcpServers": ["screens": [
            "command": "/usr/bin/nc", "args": ["-U", socket.endpoint.path]
        ]]]
        let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    #endif
}
