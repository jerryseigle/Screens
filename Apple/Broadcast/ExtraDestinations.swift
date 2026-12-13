import AVFoundation
import Foundation

/// Streaming to more than one place at once: the main stream in Settings › Streaming, plus any number of extra
/// destinations (YouTube, Facebook, a church website's server). Each gets its own connection and the same picture
/// and sound, and one that drops reconnects by itself without touching the others. Stream keys stay in the keychain.
@MainActor
final class ExtraDestinations: ObservableObject {
    static let shared = ExtraDestinations()

    struct Destination: Identifiable, Codable, Equatable {
        var id = UUID().uuidString
        var name: String
        var server: String
        var enabled = true
        var record: JSONRecord { ["id": id, "name": name, "server": server, "enabled": enabled, "has_key": Keychain.has("stream-key-" + id)] }
    }

    @Published private(set) var destinations: [Destination] = []
    @Published private(set) var status: [String: String] = [:]
    private var publishers: [String: RTMPPublisher] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private let storeKey = "studio.broadcast.extra_destinations"

    init() {
        if let data = UserDefaults.standard.data(forKey: storeKey), let saved = try? JSONDecoder().decode([Destination].self, from: data) { destinations = saved }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(destinations) { UserDefaults.standard.set(data, forKey: storeKey) }
    }

    func register(in store: StudioStore) {
        let list = CommandField.structure([CommandField("destinations", "array", "Extra destinations, each with whether it is connected.", items: ["type": "object"])])
        func snapshot() -> JSONRecord {
            ["destinations": destinations.map { destination in
                var record = destination.record
                record["status"] = status[destination.id] ?? "Off"
                return record
            }]
        }
        store.registerNativeTool(name: "list_stream_destinations", description: "List the extra places the stream also goes to, besides the main server in Settings › Streaming, and whether each is connected.",
                                 inputs: CommandField.structure([]), outputSchema: list, readOnly: true) { _ in snapshot() }
        store.registerNativeTool(name: "add_stream_destination", description: "Also stream to another RTMP server, such as YouTube or Facebook, whenever the main stream runs. The stream key is kept in the keychain.",
                                 inputs: CommandField.structure([CommandField("name", "string", "Such as YouTube."), CommandField("server", "string", "RTMP or RTMPS server address."),
                                                                 CommandField("key", "string", "Stream key.")]), outputSchema: list) { [self] args in
            let server = (args["server"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard server.hasPrefix("rtmp://") || server.hasPrefix("rtmps://") else { throw StudioError("Give an address starting with rtmp:// or rtmps://.") }
            let destination = Destination(name: args["name"] as? String ?? "Destination", server: server)
            Keychain.set("stream-key-" + destination.id, args["key"] as? String)
            destinations.append(destination)
            save()
            return snapshot()
        }
        store.registerNativeTool(name: "update_stream_destination", description: "Rename an extra destination, change its server or key, or turn it on or off.",
                                 inputs: CommandField.structure([CommandField("destination_id", "string", "Destination."), CommandField("name", "string", "Name.", required: false),
                                                                 CommandField("server", "string", "Server.", required: false), CommandField("key", "string", "New key.", required: false),
                                                                 CommandField("enabled", "boolean", "Stream to it.", required: false)]), outputSchema: list) { [self] args in
            guard let index = destinations.firstIndex(where: { $0.id == args["destination_id"] as? String }) else { throw StudioError("Choose a destination from list_stream_destinations.") }
            if let name = args["name"] as? String { destinations[index].name = name }
            if let server = args["server"] as? String { destinations[index].server = server }
            if let key = args["key"] as? String { Keychain.set("stream-key-" + destinations[index].id, key) }
            if let enabled = args["enabled"] as? Bool {
                destinations[index].enabled = enabled
                if !enabled { stop(destinations[index].id) } else if BroadcastCoordinator.shared.streaming { start(destinations[index]) }
            }
            save()
            return snapshot()
        }
        store.registerNativeTool(name: "remove_stream_destination", description: "Stop streaming to an extra destination and forget it and its key.",
                                 inputs: CommandField.structure([CommandField("destination_id", "string", "Destination.")]), outputSchema: list) { [self] args in
            let id = args["destination_id"] as? String ?? ""
            stop(id)
            Keychain.set("stream-key-" + id, nil)
            destinations.removeAll { $0.id == id }
            save()
            return snapshot()
        }
    }

    /// Called when the main stream starts and stops.
    func startAll() { destinations.filter(\.enabled).forEach(start) }
    func stopAll() { Array(tasks.keys).forEach(stop) }

    private func start(_ destination: Destination) {
        guard tasks[destination.id] == nil, let key = Keychain.get("stream-key-" + destination.id) else {
            if Keychain.get("stream-key-" + destination.id) == nil { status[destination.id] = "No stream key" }
            return
        }
        let settings = BroadcastCoordinator.shared.settings
        tasks[destination.id] = Task { [weak self] in
            while !Task.isCancelled {
                let publisher = RTMPPublisher()
                self?.status[destination.id] = "Connecting"
                do {
                    try await publisher.connect(server: destination.server, key: key, size: settings.resolution, fps: settings.fps, rate: settings.kbps * 1000)
                    self?.publishers[destination.id] = publisher
                    self?.status[destination.id] = "Live"
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(2))
                        guard await publisher.statistics().connected else { throw StudioError("Disconnected") }
                    }
                } catch {
                    self?.status[destination.id] = Task.isCancelled ? "Off" : "Reconnecting"
                }
                self?.publishers[destination.id] = nil
                await publisher.close()
                if Task.isCancelled { break }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stop(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        if let publisher = publishers.removeValue(forKey: id) { Task { await publisher.close() } }
        status[id] = "Off"
    }

    func video(_ sample: CMSampleBuffer) async { for publisher in publishers.values { await publisher.video(sample) } }
    func audio(_ sample: CMSampleBuffer) async { for publisher in publishers.values { await publisher.audio(sample) } }
}
