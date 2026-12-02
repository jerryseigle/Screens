import AppKit
@testable import Screens

/// Runs in a separate process with its own service and preview window. To exercise WebKit as well,
/// pass --web-url=http://127.0.0.1:PORT/ with a test page that returns a new title on each request.
@main struct OutputControlChecks {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let store = StudioStore(storageURL: nil)
        let suite = "ScreensOutputChecks-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        PlaybackButtonSettings(defaults: defaults).register(in: store)
        let router = OutputRouter()
        router.registerCommands(in: store)
        WebPages.shared.register(in: store)
        let tools = Dictionary(uniqueKeysWithValues: store.tools.map { ($0["name"] as! String, $0) })
        @discardableResult
        func run(_ name: String, _ args: JSONRecord = [:]) throws -> JSONRecord {
            let result = try store.perform(name, args)
            try CommandValidation.validate(result, schema: tools[name]!["outputSchema"] as! JSONRecord, key: name)
            return result
        }

        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        let imageID = try run("import_media", ["name": "Logo", "mime_type": "image/png", "data": pixel])["media_id"] as! String
        try run("show_output_overlay_image", ["output_id": "stage", "media_id": imageID])
        func channels(_ id: String) -> OutputChannels? { store.outputs.first { $0.id == id }?.channels }
        precondition(channels("stage")?.overlayImage?.id == imageID && channels("main")?.overlayImage == nil)
        try run("set_output_look", ["output_id": "stage", "follows_service": false])
        try run("show_service_text", ["channel": "overlay", "text": "Welcome"])
        precondition(channels("main")?.overlayText == "Welcome" && channels("stage")?.overlayImage?.id == imageID)
        try run("show_service_overlay_image", ["media_id": imageID])
        precondition(channels("main")?.overlayImage?.id == imageID && channels("main")?.overlayText == nil)
        try run("set_output_look", ["output_id": "stage", "follows_service": true, "visible_layers": ["message"]])
        try run("show_service_overlay_image", ["media_id": imageID])
        precondition(channels("stage")?.overlayImage == nil)
        try run("show_service_text", ["channel": "message", "text": "Service update"])
        precondition(channels("stage")?.message == "Service update" && channels("main")?.message == channels("stage")?.message)

        let settings = store.outputs.map(\.displayLook)
        let preset = try run("save_look_preset", ["name": "Fixture"])["preset"] as! JSONRecord
        try run("delete_look_preset", ["preset_id": preset["preset_id"] as! String])
        let list = try run("list_look_presets")
        precondition((list["presets"] as! [JSONRecord]).isEmpty && list["active_preset_id"] == nil)
        precondition(store.outputs.map(\.displayLook) == settings)

        let slides = store.service.items.first { $0.kind == .song && $0.slides.count > 1 }!.slides
        try run("take_service_slide", ["slide_id": slides[0].id])
        try run("set_playback_button", ["action": "previous_slide"])
        let button = try run("get_playback_button")
        precondition(button["action"] as? String == "previous_slide" && store.servicePlaybackSlideID == slides[0].id)
        try run("step_workspace_playback", ["action": "next_slide"])
        precondition(store.servicePlaybackSlideID == slides[1].id)
        try run("press_playback_button")
        precondition(store.servicePlaybackSlideID == slides[0].id)

        try run("open_output", ["output_id": "main", "destination_id": "preview"])
        defer { if router.routes["main"] != nil { _ = try? store.perform("close_output", ["output_id": "main"]) } }
        let routed = try run("list_output_destinations")
        precondition(routed["routes"] as? [String: String] == ["main": "preview"])
        let preview = app.windows.first { $0.title == "Screens • Main Auditorium" && $0.isVisible }
        precondition(preview != nil && preview?.styleMask.contains(.titled) == true)
        let held = try run("close_physical_outputs")
        precondition(held["output_ids"] as? [String] == [] && preview?.isVisible == true)
        try run("close_output", ["output_id": "main"])
        let closed = try run("list_output_destinations")
        precondition(closed["routes"] as? [String: String] == [:] && preview?.isVisible == false)
        print("Verified direct and following overlays, messages and masked layers, preset deletion, assigned transport, and preview window open/close.")

        if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--web-url=") }) {
            guard let url = URL(string: String(argument.dropFirst("--web-url=".count))), url.host == "127.0.0.1" else {
                throw StudioError("Use a local HTTP fixture at 127.0.0.1.")
            }
            let key = WebPages.Key(url: url, width: 100, height: 80, zoom: 1, refreshInterval: 0)
            func waitForTitle(differentFrom previous: String?) async throws -> String {
                for _ in 0..<120 {
                    _ = WebPages.shared.frame(for: key)
                    let pages = try run("list_web_pages")["pages"] as! [JSONRecord]
                    if let page = pages.first, page["loading"] as? Bool == false {
                        if let error = page["error"] as? String { throw StudioError(error) }
                        if let title = page["title"] as? String, title != previous { return title }
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let state = try run("list_web_pages")
                throw StudioError("Timed out waiting for a new page title after \(previous ?? "opening the page"). Reported state: \(state)")
            }
            let first = try await waitForTitle(differentFrom: nil)
            let loading = try run("reload_web_page", ["url": url.absoluteString])["pages"] as! [JSONRecord]
            precondition(loading.first?["loading"] as? Bool == true)
            let next = try await waitForTitle(differentFrom: first)
            print("Verified the displayed web page reloaded from “\(first)” to “\(next)”.")
        }
    }
}
