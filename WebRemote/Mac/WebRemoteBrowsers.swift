#if os(macOS)
import Foundation

/// The drawer belongs to one browser tab. Browsing must never select a slide on the Mac.
@MainActor
final class WebRemoteBrowsers {
    private struct Browser {
        let instance = UUID().uuidString
        var revision = 0
        var drawerOpen = false
        var source = "service"
        var serviceId: String?
        var itemId: String?
        var search = ""
        var previewSize = 50.0
        var maximumPreviewColumns: Int?
        var lastSeen = Date()

        func record(_ id: UUID) -> JSONRecord {
            let columns = maximumPreviewColumns.map { maximum in
                max(1, maximum - Int(Double(maximum) * previewSize / 100))
            }
            return ["clientId": id.uuidString, "instance": instance, "revision": revision, "drawerOpen": drawerOpen, "source": source,
                    "serviceId": serviceId as Any? ?? NSNull(), "itemId": itemId as Any? ?? NSNull(), "search": search,
                    "previewSize": previewSize, "previewColumns": columns as Any? ?? NSNull()]
        }
    }

    private enum BrowserError: LocalizedError {
        case stale, full
        var errorDescription: String? {
            switch self {
            case .stale: return "The browser selection changed. Refresh it before applying another edit."
            case .full: return "The web remote has reached its browser limit."
            }
        }
    }

    private var browsers: [UUID: Browser] = [:]
    private let clientField = CommandField("clientId", "string", "Browser tab ID from list_web_remote_browsers.")
    private var fields: [CommandField] {
        let nullableID: JSONRecord = ["type": ["string", "null"]]
        return [
            CommandField("drawerOpen", "boolean", "Open or close the service and library drawer.", required: false),
            CommandField("source", "string", "Drawer section.", required: false, choices: ["service", "library"]),
            CommandField("serviceId", schema: nullableID.merging(["description": "Service to browse, or null for a saved presentation."]) { $1 }, required: false),
            CommandField("itemId", schema: nullableID.merging(["description": "Presentation to browse, or null to clear the selection."]) { $1 }, required: false),
            CommandField("search", "string", "Filter the drawer by title.", required: false),
            CommandField("previewSize", "number", "Slide preview size from 0 (smallest) to 100 (largest). Use 50 for the default responsive grid.", required: false, min: 0, max: 100),
            CommandField("instance", "string", "Optional session instance from the last read. Rejects an edit after the host restarts.", required: false),
            CommandField("baseRevision", "integer", "Optional revision from the last read. Rejects a stale edit.", required: false, min: 0)
        ]
    }

    func register(in store: StudioStore) {
        store.registerNativeTool(name: "list_web_remote_browsers",
                                 description: "List recently connected browser tabs, their drawer and presentation selections, and their slide preview sizes and column counts.",
                                 inputs: CommandField.structure([]), readOnly: true) { [self] _ in
            pruneIdleBrowsers()
            return ["browsers": browsers.sorted { $0.value.lastSeen > $1.value.lastSeen }.map { $0.value.record($0.key) }]
        }
        store.registerNativeTool(name: "set_web_remote_browser",
                                 description: "Change one browser’s drawer, search, selected presentation or slide preview size.",
                                 inputs: CommandField.structure([clientField] + fields)) { [self] args in
            guard let id = UUID(uuidString: args["clientId"] as? String ?? ""), browsers[id] != nil else {
                throw StudioError("That browser is no longer connected.")
            }
            return try update(id, with: args.filter { $0.key != "clientId" })
        }
    }

    func handle(_ request: WebRemoteRequest, store: StudioStore) -> WebRemoteResponse {
        guard let id = request.clientId else { return .error(400, "Missing browser ID.") }
        do {
            if browsers[id] == nil {
                pruneIdleBrowsers()
                guard browsers.count < 256 else { throw BrowserError.full }
                let liveItem = store.servicePlaybackSlideID.flatMap { slideId in
                    store.service.items.first { $0.slides.contains { $0.id == slideId } }
                }
                browsers[id] = Browser(serviceId: store.service.id, itemId: (liveItem ?? store.selectedItem ?? store.service.items.first)?.id)
            }
            guard var browser = browsers[id] else { throw StudioError("The browser session has expired.") }
            browser.lastSeen = .now
            if let header = request.headers["x-screens-max-columns"], let maximum = Int(header), [3, 5].contains(maximum) {
                browser.maximumPreviewColumns = maximum
            }
            browsers[id] = browser
            let result: JSONRecord
            if request.method == "POST" {
                guard let changes = try JSONSerialization.jsonObject(with: request.body) as? JSONRecord else {
                    throw StudioError("Supply the fields to change.")
                }
                result = try update(id, with: changes)
            } else {
                result = browser.record(id)
            }
            return WebRemoteResponse(body: try JSONSerialization.data(withJSONObject: result))
        } catch BrowserError.stale {
            return .error(409, BrowserError.stale.localizedDescription)
        } catch BrowserError.full {
            return .error(503, BrowserError.full.localizedDescription)
        } catch {
            return .error(400, error.localizedDescription)
        }
    }

    private func update(_ id: UUID, with changes: JSONRecord) throws -> JSONRecord {
        guard var browser = browsers[id] else { throw StudioError("That browser is no longer connected.") }
        try CommandValidation.validate(changes, schema: CommandField.structure(fields), key: "browser")
        if let instance = changes["instance"] as? String, instance != browser.instance { throw BrowserError.stale }
        if let revision = changes["baseRevision"] as? NSNumber, revision.intValue != browser.revision { throw BrowserError.stale }
        if let open = changes["drawerOpen"] as? Bool { browser.drawerOpen = open }
        if let source = changes["source"] as? String { browser.source = source }
        if let size = changes["previewSize"] as? NSNumber { browser.previewSize = size.doubleValue }
        if let search = changes["search"] as? String {
            guard search.count <= 512 else { throw StudioError("Search accepts up to 512 characters.") }
            browser.search = search
        }
        if let value = changes["serviceId"] { browser.serviceId = try optionalID(value) }
        if let value = changes["itemId"] { browser.itemId = try optionalID(value) }
        browser.revision += 1
        browsers[id] = browser
        return browser.record(id)
    }

    private func optionalID(_ value: Any) throws -> String? {
        if value is NSNull { return nil }
        guard let id = value as? String, !id.isEmpty, id.utf8.count <= 1024 else {
            throw StudioError("Use an ID from the web remote catalog or null.")
        }
        return id
    }

    private func pruneIdleBrowsers() {
        let cutoff = Date.now.addingTimeInterval(-2 * 60 * 60)
        browsers = browsers.filter { $0.value.lastSeen > cutoff }
    }
}
#endif
