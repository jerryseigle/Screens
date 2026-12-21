import Foundation
import Network

/// Whether this Mac has a way to the internet right now, as macOS reports it. The signed-out icon beside the workspace
/// menu waits for it, because without the internet nobody could sign in anyway.
@MainActor
final class InternetConnection: ObservableObject {
    static let shared = InternetConnection()

    @Published private(set) var isOnline = true
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in InternetConnection.shared.isOnline = online }
        }
        monitor.start(queue: DispatchQueue(label: "com.churchpolished.screens.internet"))
    }
}
