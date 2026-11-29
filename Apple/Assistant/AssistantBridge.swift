import SwiftUI

@MainActor
final class AssistantBridge: ObservableObject {
    static let shared = AssistantBridge()

    #if os(macOS)
    @Published private(set) var isEnabled = false
    @Published private(set) var clientCount = 0
    @Published private(set) var problem: String?
    @Published var launchMessage: String?
    @Published var configurationCopied = false
    private var socket: LocalAssistantSocket?
    private weak var store: StudioStore?
    private let preference = "screens.allowLocalAssistants"
    #endif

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

    #if os(macOS)
    func setEnabled(_ enabled: Bool) {
        problem = nil
        guard let store else { return }
        if enabled, socket == nil {
            let endpoint = LocalAssistantSocket(store: store) { [weak self] count in self?.clientCount = count }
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
        ScreensPreferences.current.set(isEnabled, forKey: preference)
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
