import AppKit
import Combine
import Network
import SwiftUI

/// TEMPORARY (branch remote-control-temp-dec6th, never merged into main): a remote control in any browser on the
/// church's own network. The Mac serves one page on a fixed port, with the open service's slides, timers, music,
/// Looks and the layer clears. It needs no cloud or account. It has no MCP commands on purpose, because it is
/// temporary; the page runs Screens' existing commands, limited to the ones a remote needs.
@MainActor
final class WebRemote: ObservableObject {
    static let shared = WebRemote()

    /// The port the remote tries first, so its address stays the same. The next free one is used only when another
    /// app already has it.
    static let preferredPort: UInt16 = 7730
    private static let enabledKey = "webRemoteEnabled"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: WebRemote.enabledKey)
    @Published private(set) var port: UInt16?
    @Published private(set) var problem: String?

    private var listener: NWListener?
    private var thumbnails: [String: (slide: StudioSlide, data: Data)] = [:]

    /// Commands the page may run. Everything else is refused.
    private static let allowed: Set<String> = [
        "take_service_slide", "step_workspace_playback", "select_output", "clear_output", "clear_output_channel",
        "show_slide", "set_playback_scope", "set_output_look",
        "start_timer", "stop_timer", "toggle_timer", "reset_timer", "apply_look_preset",
        "play_music_playlist", "play_music_track", "pause_music", "resume_music", "stop_music", "next_music_track",
        "previous_music_track", "fade_out_music"
    ]

    /// The addresses to open on a phone or tablet, best first.
    var addresses: [String] {
        guard let port else { return [] }
        return Self.localIPv4Addresses().map { "http://\($0):\(port)" }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        on ? start() : stop()
    }

    /// Starts the remote at launch when it was left on.
    func restore() { if enabled { start() } }

    private func start(trying candidate: UInt16 = WebRemote.preferredPort) {
        stop()
        problem = nil
        guard candidate < Self.preferredPort + 20, let number = NWEndpoint.Port(rawValue: candidate),
              let made = try? NWListener(using: .tcp, on: number) else {
            problem = "Couldn't find a free port for the remote."
            return
        }
        made.newConnectionHandler = { connection in
            connection.start(queue: .main)
            Task { @MainActor in WebRemote.shared.serve(connection) }
        }
        made.stateUpdateHandler = { state in
            Task { @MainActor in
                switch state {
                case .ready: WebRemote.shared.port = candidate
                case .failed:
                    // Another app has this port: try the next one.
                    WebRemote.shared.start(trying: candidate + 1)
                default: break
                }
            }
        }
        listener = made
        made.start(queue: .main)
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        port = nil
    }

    // MARK: Requests

    private func serve(_ connection: NWConnection) {
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
            Task { @MainActor in
                let pending = buffer + (data ?? Data())
                if let request = HTTPControl.parse(pending) {
                    let response = await WebRemote.shared.respond(to: request)
                    var head = "HTTP/1.1 \(response.status) OK\r\nContent-Length: \(response.body.count)\r\nContent-Type: \(response.type)\r\nConnection: close\r\n"
                    head += response.cache ? "Cache-Control: max-age=86400\r\n\r\n" : "Cache-Control: no-store\r\n\r\n"
                    connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
                } else if complete || error != nil || pending.count > 1_048_576 {
                    connection.cancel()
                } else {
                    WebRemote.shared.read(connection, buffer: pending)
                }
            }
        }
    }

    private struct Reply {
        var status = 200
        var body = Data()
        var type = "application/json"
        var cache = false
        static func json(_ value: Any, status: Int = 200) -> Reply {
            Reply(status: status, body: (try? JSONSerialization.data(withJSONObject: value)) ?? Data())
        }
    }

    private func respond(to request: HTTPControl.Request) async -> Reply {
        // A web page from another site cannot drive Screens: a page's own requests carry this computer's address.
        if let origin = request.headers["origin"], let host = request.headers["host"], !origin.hasSuffix("//" + host) {
            return .json(["error": "Requests from other web pages are refused."], status: 403)
        }
        guard let store = ScreensSessionAccess.store else { return .json(["error": "Screens is starting."], status: 500) }
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            guard let url = Bundle.main.url(forResource: "web-remote", withExtension: "html") ?? Bundle.main.url(forResource: "web-remote", withExtension: "html", subdirectory: "WebRemote"),
                  let page = try? Data(contentsOf: url) else {
                return .json(["error": "The remote page is missing from this copy of Screens."], status: 500)
            }
            return Reply(body: page, type: "text/html; charset=utf-8")
        case ("GET", "/api/state"):
            return .json(await state(store))
        case ("GET", "/api/thumbnail"):
            guard let data = thumbnail(request.query["slide"] ?? "", store: store) else { return .json(["error": "No such slide."], status: 404) }
            return Reply(body: data, type: "image/jpeg", cache: true)
        case ("POST", "/api/run"):
            guard let record = try? JSONSerialization.jsonObject(with: request.body) as? JSONRecord, let name = record["command"] as? String else {
                return .json(["error": "Send a command."], status: 400)
            }
            guard Self.allowed.contains(name) else { return .json(["error": "The remote can't do that."], status: 403) }
            var arguments = record["arguments"] as? JSONRecord ?? [:]
            if name == "set_output_look" {
                // The remote changes only whether a display follows the service, never the rest of its Look.
                guard let output = arguments["output_id"] as? String, let follows = arguments["follows_service"] as? Bool else {
                    return .json(["error": "Choose a display."], status: 400)
                }
                arguments = ["output_id": output, "follows_service": follows]
            }
            do {
                return .json(try await store.performAsync(name, arguments, source: "Web remote"))
            } catch {
                return .json(["error": error.localizedDescription], status: 400)
            }
        default:
            return .json(["error": "Not found."], status: 404)
        }
    }

    /// Everything the page shows, read in one request it repeats every second.
    private func state(_ store: StudioStore) async -> JSONRecord {
        let service = store.service
        // Live and Next follow the same destination as Screens' own slide grid: following displays or one display.
        let live = PlaybackButtonSettings.shared.currentSlideID(in: store)
        let playback = (try? await store.performAsync("get_playback_scope", [:], source: "Web remote")) ?? [:]
        let timers = (try? await store.performAsync("list_timers", [:], source: "Web remote"))?["timers"] ?? []
        let looks = (try? await store.performAsync("list_look_presets", [:], source: "Web remote")) ?? [:]
        let music = (try? await store.performAsync("get_music_status", [:], source: "Web remote")) ?? [:]
        let library = (try? await store.performAsync("list_music", [:], source: "Web remote")) ?? [:]
        let now = Date()
        var record: JSONRecord = [
            "service": ["title": service.title, "items": service.items.map { item in
                ["id": item.id, "title": item.title, "section": item.section, "kind": item.kind.rawValue,
                 "slides": item.slides.map { slide in
                     ["id": slide.id, "label": slide.label, "version": Self.version(of: slide)] as JSONRecord
                 }] as JSONRecord
            }],
            "outputs": store.outputs.map { output in
                ["id": output.id, "name": output.name,
                 "follows": output.displayLook.followsService,
                 "active": LiveChannel.allCases.filter(output.isActive).map(\.rawValue),
                 "can_clear_all": output.canClearAll(at: now)] as JSONRecord
            },
            "channels": LiveChannel.allCases.map { ["id": $0.rawValue, "title": $0.title] },
            "playback": playback,
            "timers": timers,
            "looks": ["presets": (looks["presets"] as? [JSONRecord] ?? []).map { ["id": $0["preset_id"] ?? $0["id"] ?? "", "name": $0["name"] ?? ""] },
                      "active_id": looks["active_preset_id"] ?? NSNull()],
            "music": music,
            "playlists": library["playlists"] ?? [],
            "tracks": library["tracks"] ?? []
        ]
        record["live_slide_id"] = live
        record["selected_output_id"] = store.selectedOutput?.id
        return record
    }

    private static func version(of slide: StudioSlide) -> String {
        let data = (try? JSONEncoder().encode(slide)) ?? Data()
        var hasher = Hasher()
        hasher.combine(data)
        return String(UInt(bitPattern: hasher.finalize()), radix: 36)
    }

    /// A picture of one slide, drawn as the slide grid draws it and kept until the slide changes.
    private func thumbnail(_ slideID: String, store: StudioStore) -> Data? {
        guard let item = store.service.items.first(where: { $0.slides.contains { $0.id == slideID } }),
              let slide = item.slides.first(where: { $0.id == slideID }) else { return nil }
        if let known = thumbnails[slideID], known.slide == slide { return known.data }
        let size = CGSize(width: 480, height: 270)
        let canvas = SlideCanvas(slide: slide, media: store.media(for: slide), emphasizesSongLyrics: item.kind == .song)
            .environment(\.slideObjectMedia, store.service.media)
            .environment(\.capturesDeskMedia, true)
            .frame(width: size.width, height: size.height)
            .background(Color.black)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        if let data {
            if thumbnails.count > 600 { thumbnails.removeAll() }
            thumbnails[slideID] = (slide, data)
        }
        return data
    }

    /// This Mac's addresses on the local network, Wi-Fi and Ethernet first.
    private static func localIPv4Addresses() -> [String] {
        var found: [(name: String, address: String)] = []
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return [] }
        defer { freeifaddrs(first) }
        for pointer in sequence(first: start, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            let text = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if text.hasPrefix("169.254.") { continue }
            found.append((name, text))
        }
        return found.sorted { ($0.name.hasPrefix("en") ? 0 : 1, $0.name) < ($1.name.hasPrefix("en") ? 0 : 1, $1.name) }.map(\.address)
    }
}
