import AppKit
import Combine
import Network
import SwiftUI

/// TEMPORARY (branch remote-control-temp-dec13, never merged into main): a remote control in any browser on the
/// church's own network. The Mac serves one page on a fixed port, with the service's slides, the Bible, cameras, sound,
/// streaming and recording, displays, Looks and timers. It needs no cloud or account. The page runs Screens' existing
/// commands, limited to the ones listed here, always on this Mac and its own displays.
@MainActor
final class WebRemote: ObservableObject {
    static let shared = WebRemote()

    /// The port the remote tries first, so its address stays the same. The next free one is used only when another
    /// app already has it.
    static let preferredPort: UInt16 = 7730
    private static let enabledKey = "webRemoteEnabled", codeKey = "webRemoteCode", asksKey = "webRemoteAsksForCode"
    private static let defaults = ScreensPreferences.current

    @Published private(set) var enabled = WebRemote.defaults.bool(forKey: WebRemote.enabledKey)
    /// A phone needs the code once before it can control anything.
    @Published private(set) var asksForCode = WebRemote.defaults.bool(forKey: WebRemote.asksKey)
    @Published private(set) var port: UInt16?
    @Published private(set) var problem: String?

    private var listener: NWListener?
    private var thumbnails: [String: (slide: StudioSlide, data: Data)] = [:]
    private var versions: [String: (slide: StudioSlide, version: String)] = [:]
    private var displays: [String: (capture: FeedCapture, data: Data?, at: Date)] = [:]
    private var wrongCodes = 0, lockedUntil = Date.distantPast

    /// Commands the page may run. Everything else is refused.
    private static let allowed: Set<String> = [
        // Running the service
        "take_service_slide", "step_workspace_playback", "select_output", "clear_output", "clear_output_channel", "clear_to_logo",
        "show_slide", "set_playback_scope", "start_timer", "stop_timer", "toggle_timer", "reset_timer",
        "play_music_playlist", "play_music_track", "pause_music", "resume_music", "stop_music", "next_music_track",
        "previous_music_track", "fade_out_music", "play_service_media", "show_media",
        // Editing slides
        "set_slide_words", "edit_text", "edit_slide", "add_slide", "duplicate_slide", "delete_slide", "move_slide", "undo",
        // The Bible
        "set_scripture_browser", "show_scripture", "step_scripture", "add_previewed_scripture", "set_bible_setup", "create_bible_template",
        // Displays and Looks
        "set_audience_screens", "add_output", "remove_output", "rename_output", "set_display_role", "set_output_screen", "open_output",
        "close_output", "set_output_look", "set_output_stage_layout", "identify_displays", "apply_look_preset", "save_look_preset", "delete_look_preset",
        // Inputs and sound
        "show_video_input", "create_video_input", "update_video_input", "delete_video_input", "create_audio_input", "update_audio_input",
        "delete_audio_input", "set_input_settings", "set_input_channel", "set_input_channels", "set_audio_routing", "set_audio_output_routing",
        // Streaming and recording
        "set_broadcast_settings", "set_stream_details", "save_stream_setup", "start_stream", "stop_stream", "start_recording", "stop_recording",
        "finish_youtube_broadcast"
    ]

    /// What the page may read along with the state, for the tab it has open.
    private static let readable: Set<String> = [
        "get_scripture_browser", "get_bible_setup", "list_bible_books", "list_presentation_themes", "list_stage_layouts", "get_inputs",
        "list_live_sources", "list_audio_devices", "get_audio_routing", "get_broadcast_settings", "get_youtube_status", "list_stream_setups",
        "list_youtube_broadcasts", "get_stream_chat", "list_media", "get_permissions"
    ]

    func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("enabled", "boolean", "The remote is on."), CommandField("asks_for_code", "boolean", "A phone needs the code shown in Settings once."),
            CommandField("addresses", "array", "Where to open it on the same network.", items: ["type": "string"]),
            CommandField("problem", "string", "Why it could not start, or empty.")])
        let report = { [self] () -> JSONRecord in ["enabled": enabled, "asks_for_code": asksForCode, "addresses": addresses, "problem": problem ?? ""] }
        store.registerNativeTool(name: "get_web_remote", description: "Read the web remote in Settings › Remote Control: whether it is on and the address a phone or tablet on the same network opens.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in report() }
        store.registerNativeTool(name: "set_web_remote", description: "Turn the web remote in Settings › Remote Control on or off, or choose whether a phone needs the code shown there the first time.",
                                 inputs: CommandField.structure([CommandField("enabled", "boolean", "Turn the remote on or off.", required: false),
                                                                 CommandField("asks_for_code", "boolean", "Ask each phone for the code once.", required: false)]), outputSchema: state) { [self] args in
            if let asks = args["asks_for_code"] as? Bool { asksForCode = asks; Self.defaults.set(asks, forKey: Self.asksKey) }
            if let on = args["enabled"] as? Bool, on != enabled { setEnabled(on) }
            return report()
        }
    }

    /// Six digits a phone gives once. It stays the same so phones that have it keep working.
    var code: String {
        if let saved = Self.defaults.string(forKey: Self.codeKey) { return saved }
        let made = String(format: "%06d", Int.random(in: 0...999_999))
        Self.defaults.set(made, forKey: Self.codeKey)
        return made
    }

    /// The address with the code in it, for the QR code, so scanning is all a phone needs.
    var scanAddress: String? { addresses.first.map { asksForCode ? $0 + "/?code=" + code : $0 } }

    /// The addresses to open on a phone or tablet, best first.
    var addresses: [String] {
        guard let port else { return [] }
        return Self.localIPv4Addresses().map { "http://\($0):\(port)" }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        Self.defaults.set(on, forKey: Self.enabledKey)
        on ? start() : stop()
    }

    /// Starts the remote at launch when it was left on.
    func restore() { if enabled { start() } }

    private func start(trying candidate: UInt16 = WebRemote.preferredPort) {
        stop()
        problem = nil
        guard candidate < Self.preferredPort + 20, let number = NWEndpoint.Port(rawValue: candidate),
              let made = try? NWListener(using: Self.parameters, on: number) else {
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

    /// Notices phones that went to sleep, so their connections don't pile up.
    private static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20
        tcp.noDelay = true
        return NWParameters(tls: nil, tcp: tcp)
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
                    var head = "HTTP/1.1 \(response.status) OK\r\nContent-Length: \(response.body.count)\r\nContent-Type: \(response.type)\r\nConnection: keep-alive\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\n"
                    if let cookie = response.cookie { head += "Set-Cookie: screens_remote=\(cookie); Max-Age=31536000; Path=/; HttpOnly; SameSite=Strict\r\n" }
                    if let location = response.location { head += "Location: \(location)\r\n" }
                    head += response.cache ? "Cache-Control: max-age=86400\r\n\r\n" : "Cache-Control: no-store\r\n\r\n"
                    // The same connection carries the next request, so live pictures don't reconnect for every frame.
                    connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { failure in
                        if failure != nil || complete { connection.cancel() } else { Task { @MainActor in WebRemote.shared.serve(connection) } }
                    })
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
        var cookie: String?
        var location: String?
        static func json(_ value: Any, status: Int = 200) -> Reply {
            Reply(status: status, body: (try? JSONSerialization.data(withJSONObject: value)) ?? Data())
        }
    }

    /// Everything the page does is on this Mac, even while the operator here is running another one.
    private func respond(to request: HTTPControl.Request) async -> Reply {
        await ThisMac.$only.withValue(true) { await answer(request) }
    }

    private func answer(_ request: HTTPControl.Request) async -> Reply {
        // A web page from another site cannot drive Screens: a page's own requests carry this computer's address, and a
        // name someone else points at this computer is not one of them.
        let host = request.headers["host"] ?? ""
        guard Self.isLocalAddress(host) else { return .json(["error": "Open the remote with the address shown in Settings."], status: 403) }
        if let origin = request.headers["origin"], !origin.hasSuffix("//" + host) {
            return .json(["error": "Requests from other web pages are refused."], status: 403)
        }
        if let refusal = checkCode(request) { return refusal }
        guard let store = ScreensSessionAccess.store else { return .json(["error": "Screens is starting."], status: 500) }
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            guard let url = Bundle.main.url(forResource: "web-remote", withExtension: "html") ?? Bundle.main.url(forResource: "web-remote", withExtension: "html", subdirectory: "WebRemote"),
                  let page = try? Data(contentsOf: url) else {
                return .json(["error": "The remote page is missing from this copy of Screens."], status: 500)
            }
            return Reply(body: page, type: "text/html; charset=utf-8")
        case ("GET", "/api/state"):
            return .json(await state(store, with: (request.query["with"] ?? "").split(separator: ",").map(String.init)))
        case ("GET", "/api/thumbnail"):
            guard let data = thumbnail(request.query["slide"] ?? "", store: store) else { return .json(["error": "No such slide."], status: 404) }
            return Reply(body: data, type: "image/jpeg", cache: true)
        case ("GET", "/api/bible"):
            // A Bible slide is in the chapter that is open, not in the service.
            guard let id = request.query["id"], id.hasPrefix(BibleSlides.idPrefix), let data = thumbnail(id, store: store) else { return .json(["error": "No such slide."], status: 404) }
            return Reply(body: data, type: "image/jpeg", cache: true)
        case ("GET", "/api/slide"):
            return slideWords(request.query["id"] ?? "", store: store)
        case ("GET", "/api/media"):
            guard let asset = store.service.media.first(where: { $0.id == request.query["id"] }) else { return .json(["error": "No such media."], status: 404) }
            guard let data = picture("media|" + asset.id, of: StudioSlide(id: asset.id, label: asset.name, theme: .ink, objects: []), media: asset, store: store) else { return .json([:], status: 404) }
            return Reply(body: data, type: "image/jpeg", cache: true)
        case ("GET", "/api/input"):
            return await inputPicture(request.query["id"] ?? "", store: store)
        case ("GET", "/api/display"):
            return await displayPicture(request.query["id"] ?? "", store: store)
        case ("POST", "/api/run"):
            guard let record = try? JSONSerialization.jsonObject(with: request.body) as? JSONRecord, let name = record["command"] as? String else {
                return .json(["error": "Send a command."], status: 400)
            }
            let reads = Self.readable.contains(name)
            guard reads || Self.allowed.contains(name) else { return .json(["error": "The remote can't do that."], status: 403) }
            let arguments = record["arguments"] as? JSONRecord ?? [:]
            // The page is not encrypted, so a stream key is only ever typed on the Mac itself.
            guard arguments["stream_key"] == nil else { return .json(["error": "Enter the stream key on the Mac, in Settings › Streaming."], status: 403) }
            do {
                let result = try await store.performAsync(name, arguments, source: "Web remote")
                return .json(JSONSerialization.isValidJSONObject(result) ? result : [:])
            } catch {
                return .json(["error": error.localizedDescription], status: 400)
            }
        default:
            return .json(["error": "Not found."], status: 404)
        }
    }

    /// An IP address, localhost or the Mac's own .local name.
    private static func isLocalAddress(_ host: String) -> Bool {
        let name = host.split(separator: ":").first.map(String.init)?.lowercased() ?? ""
        return name == "localhost" || name.hasSuffix(".local") || IPv4Address(name) != nil
    }

    /// Nil when the phone may go on: no code is asked for, or it has given the right one before.
    private func checkCode(_ request: HTTPControl.Request) -> Reply? {
        guard asksForCode else { return nil }
        let cookies = (request.headers["cookie"] ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        if cookies.contains("screens_remote=" + code) { return nil }
        if Date() < lockedUntil { return Self.codePage("Too many tries. Wait a minute, then try again.") }
        guard let given = request.query["code"] else {
            return request.path.hasPrefix("/api/") ? .json(["error": "Reload this page and enter the code.", "needs_code": true], status: 401) : Self.codePage(nil)
        }
        if given.filter(\.isNumber) == code {
            wrongCodes = 0
            return Reply(status: 303, cookie: code, location: "/")
        }
        wrongCodes += 1
        if wrongCodes >= 8 { wrongCodes = 0; lockedUntil = Date().addingTimeInterval(60) }
        return Self.codePage("That code didn't work.")
    }

    private static func codePage(_ problem: String?) -> Reply {
        let page = """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Screens Remote</title>
        <style>body{margin:0;height:100vh;display:grid;place-items:center;background:#141416;color:#F5F5F7;font:17px -apple-system,system-ui,sans-serif;text-align:center}
        input{font-size:30px;letter-spacing:.2em;width:8em;text-align:center;padding:12px;border-radius:14px;border:1px solid #444;background:#26262A;color:inherit}
        button{display:block;margin:16px auto;font:600 17px -apple-system,system-ui,sans-serif;padding:13px 34px;border:0;border-radius:24px;background:#5CB0FF;color:#0B1A2A}p{color:#A9ACB4}b{color:#FF5F57;font-weight:500}</style></head>
        <body><form action="/" method="get"><h2>Screens Remote</h2><p>Enter the code from Settings › Remote Control on the Mac.</p><input name="code" inputmode="numeric" autocomplete="off" autofocus><button>Continue</button><b>\(problem ?? "")</b></form></body></html>
        """
        return Reply(status: problem == nil ? 200 : 401, body: Data(page.utf8), type: "text/html; charset=utf-8")
    }

    private func read(_ name: String, _ store: StudioStore) async -> JSONRecord {
        (try? await store.performAsync(name, [:], source: "Web remote")) ?? [:]
    }

    /// Everything the page shows, read in one request it repeats every second, with what the open tab asks for.
    private func state(_ store: StudioStore, with extras: [String]) async -> JSONRecord {
        let service = store.service, shown = MacDisplays.shared.ofThisMac(store.ownOutputs)
        // Live and Next follow the same destination as Screens' own slide grid: following displays or one display.
        let live = PlaybackButtonSettings.shared.currentSlideID(in: store, here: true)
        let looks = await read("list_look_presets", store), music = await read("get_music_status", store), library = await read("list_music", store)
        let router = OutputRouter.shared, now = Date()
        var record: JSONRecord = [
            "service": ["title": service.title, "items": service.items.map { item in
                ["id": item.id, "title": item.title, "section": item.section, "kind": item.kind.rawValue,
                 "slides": item.slides.map { slide in
                     ["id": slide.id, "label": slide.label, "version": version(of: slide), "disabled": slide.disabled == true] as JSONRecord
                 }] as JSONRecord
            }],
            "outputs": shown.map { output in
                let screen = router.routes[output.id].flatMap { $0 == "preview" ? nil : $0 }
                var entry: JSONRecord = ["id": output.id, "name": output.name, "follows": output.displayLook.followsService, "stage": output.isStageScreen,
                    "active": LiveChannel.allCases.filter(output.isActive).map(\.rawValue), "can_clear_all": output.canClearAll(at: now),
                    "on_screen": screen != nil, "layers": output.displayLook.visibleLayers.map(\.rawValue),
                    "words_only": output.displayLook.wordsOnlyForSongs == true, "video": output.channels?.video?.liveSource?.inputID ?? ""]
                entry["theme_id"] = output.displayLook.themeID
                entry["stage_layout_id"] = output.displayLook.stageLayoutID
                entry["screen"] = output.assignedScreen
                return entry
            },
            "channels": LiveChannel.allCases.map { ["id": $0.rawValue, "title": $0.title] },
            "screens": screens(),
            "audience_on": !AudienceSwitch.shared.showing(store, router).isEmpty,
            "playback": await read("get_playback_scope", store),
            "broadcast": await read("get_broadcast_status", store),
            "timers": await read("list_timers", store)["timers"] ?? [],
            "looks": ["presets": (looks["presets"] as? [JSONRecord] ?? []).map { ["id": $0["preset_id"] ?? "", "name": $0["name"] ?? ""] },
                      "active_id": looks["active_preset_id"] ?? NSNull()],
            "music": music,
            "playlists": library["playlists"] ?? [],
            "tracks": library["tracks"] ?? []
        ]
        record["live_slide_id"] = live
        record["selected_output_id"] = shown.first { $0.id == store.session.selectedOutputID }?.id ?? shown.first?.id
        var read: JSONRecord = [:]
        for name in extras where Self.readable.contains(name) { read[name] = await self.read(name, store) }
        record["read"] = read
        if extras.contains("get_inputs") {
            record["connected_inputs"] = store.showSetup.inputs.videoInputs.filter { LiveSources.shared.isConnected($0.source.fillID) }.map(\.id)
        }
        if extras.contains("get_scripture_browser") {
            let slides = ScriptureBrowser.shared.slides(in: store)
            record["bible_versions"] = slides.map(version(of:))
        }
        return JSONSerialization.isValidJSONObject(record) ? record : ["error": "Screens couldn't describe its state."]
    }

    /// The screens connected to this Mac, with the ID set_output_screen takes and the one open_output takes.
    private func screens() -> [JSONRecord] {
        let computer = CloudAccount.shared.settings.computerID
        return KnownScreens.localDisplays().map { display in
            ["id": computer + "/" + display.key, "destination_id": OutputRouter.screenID(display.screen) ?? "", "name": display.screen.localizedName,
             "size": "\(display.width) × \(display.height)", "operator": OutputRouter.screenID(display.screen) == OutputRouter.shared.operatorScreenID]
        }
    }

    /// Changes whenever the slide does, so the page keeps a picture until then.
    private func version(of slide: StudioSlide) -> String {
        if let known = versions[slide.id], known.slide == slide { return known.version }
        var hasher = Hasher()
        hasher.combine((try? JSONEncoder().encode(slide)) ?? Data())
        let version = String(UInt(bitPattern: hasher.finalize()), radix: 36)
        if versions.count > 4000 { versions.removeAll() }
        versions[slide.id] = (slide, version)
        return version
    }

    /// A slide's text boxes, for editing.
    private func slideWords(_ id: String, store: StudioStore) -> Reply {
        guard let item = store.service.items.first(where: { $0.slides.contains { $0.id == id } }), let slide = item.slides.first(where: { $0.id == id }) else {
            return .json(["error": "That slide was removed."], status: 404)
        }
        return .json(["id": slide.id, "item_id": item.id, "label": slide.label, "boxes": slide.objects.filter { $0.elementKind == .text && $0.hidden != true }.map {
            ["id": $0.id, "name": $0.name, "text": $0.text, "font_size": $0.fontSize, "color": $0.color]
        }])
    }

    // MARK: Pictures

    /// A camera's newest picture, small enough for a phone. Asking starts the camera, which stops a few seconds after
    /// nobody asks.
    private func inputPicture(_ id: String, store: StudioStore) async -> Reply {
        guard let input = store.showSetup.inputs.videoInputs.first(where: { $0.id == id }) else { return .json(["error": "That input was removed."], status: 404) }
        guard let frame = LiveVideoGrid.frame(input), let data = await Self.jpeg(frame) else { return .json(["error": "No picture yet."], status: 404) }
        return Reply(body: data, type: "image/jpeg")
    }

    /// What a display shows now, drawn as its card and its screen are, at most a few times a second.
    private func displayPicture(_ id: String, store: StudioStore) async -> Reply {
        guard let output = store.ownOutputs.first(where: { $0.id == id }) else { return .json(["error": "That display was removed."], status: 404) }
        if let last = displays[id], let data = last.data, Date().timeIntervalSince(last.at) < 0.2 { return Reply(body: data, type: "image/jpeg") }
        guard let capture = displays[id]?.capture ?? (try? FeedCapture(size: .hd)) else { return .json([:], status: 404) }
        displays[id] = (capture, displays[id]?.data, Date())
        guard let buffer = capture.image(for: output) else { return .json([:], status: 404) }
        let picture = CIImage(cvPixelBuffer: buffer)
        guard let frame = Self.drawing.createCGImage(picture, from: picture.extent), let data = await Self.jpeg(frame) else { return .json([:], status: 404) }
        displays[id]?.data = data
        return Reply(body: data, type: "image/jpeg")
    }

    private static let drawing = CIContext(options: [.cacheIntermediates: false])

    /// Made smaller and compressed away from the main thread, which is busy running the service.
    private static func jpeg(_ image: CGImage) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            let width = min(640, image.width), height = max(1, image.height * width / max(1, image.width))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) }
        }.value
    }

    /// A picture of one slide, drawn as the slide grid draws it and kept until the slide changes.
    private func thumbnail(_ slideID: String, store: StudioStore) -> Data? {
        if let slide = ScriptureBrowser.shared.slides(in: store).first(where: { $0.id == slideID }) {
            return picture(slideID, of: slide, media: store.session.bibleTemplate.media.first { $0.id == slide.backgroundMediaID }, objectMedia: store.session.bibleTemplate.media, store: store)
        }
        guard let item = store.service.items.first(where: { $0.slides.contains { $0.id == slideID } }),
              let slide = item.slides.first(where: { $0.id == slideID }) else { return nil }
        return picture(slideID, of: slide, media: store.media(for: slide), isSong: item.kind == .song, store: store)
    }

    private func picture(_ key: String, of slide: StudioSlide, media: MediaAsset?, objectMedia: [MediaAsset] = [], isSong: Bool = false, store: StudioStore) -> Data? {
        if let known = thumbnails[key], known.slide == slide { return known.data }
        let size = CGSize(width: 480, height: 270)
        let canvas = SlideCanvas(slide: slide, media: media, emphasizesSongLyrics: isSong)
            .environment(\.slideObjectMedia, objectMedia + store.service.media)
            .environment(\.capturesDeskMedia, true)
            .frame(width: size.width, height: size.height)
            .background(Color.black)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        if let data {
            if thumbnails.count > 600 { thumbnails.removeAll() }
            thumbnails[key] = (slide, data)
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
