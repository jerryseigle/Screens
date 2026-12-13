import Foundation

/// Works beside ProPresenter through its published network API, read only: follows the slide it has live,
/// so a stream or stage output can run from Screens, and brings its playlists, songs, timers and messages over.
/// Endpoints are the ones ProPresenter documents at openapi.propresenter.com.
@MainActor
final class ProPresenterLinkService: ObservableObject {
    static let shared = ProPresenterLinkService()

    @Published private(set) var connected = false
    @Published private(set) var presentation: String?
    @Published private(set) var slideIndex: Int?
    @Published private(set) var slideText: String?
    @Published private(set) var issue: String?
    private var task: Task<Void, Never>?
    private var lastShown: String?
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        let statusSchema = CommandField.structure([
            CommandField("following", "boolean", "Screens is following ProPresenter."), CommandField("connected", "boolean", "ProPresenter answered."),
            CommandField("presentation", "string", "ProPresenter's live presentation.", required: false),
            CommandField("slide_index", "integer", "Its live slide.", required: false), CommandField("slide_text", "string", "The slide's words.", required: false),
            CommandField("issue", "string", "Why following is not working.", required: false)
        ])
        store.registerNativeTool(name: "get_propresenter_status", description: "Read whether Screens is following ProPresenter, whether ProPresenter answers, and what it has live.",
                                 inputs: CommandField.structure([]), outputSchema: statusSchema, readOnly: true) { [self] _ in status() }
        store.registerNativeAsyncTool(name: "test_propresenter_connection", description: "Ask ProPresenter for its version to check the address and port in set_propresenter_link. Turn on Network in ProPresenter's settings first.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("ok", "boolean", "ProPresenter answered."), CommandField("version", "string", "What it reported.", required: false)])) { [self] _ in
            let version = try await get("version")
            return ["ok": true, "version": ((version as? JSONRecord)?["host_description"] as? String) ?? "ProPresenter"]
        }
        store.registerNativeAsyncTool(name: "import_from_propresenter", description: "Bring a church over from ProPresenter in one step, with ProPresenter open and Network on: its playlists become services, each presentation's words become slides with their groups, and its timers and messages are recreated. ProPresenter is only read, never changed.",
                                      inputs: CommandField.structure([
                                        CommandField("playlists", "boolean", "Bring playlists over as services. Defaults to true.", required: false),
                                        CommandField("timers", "boolean", "Bring timers over. Defaults to true.", required: false),
                                        CommandField("messages", "boolean", "Bring messages over. Defaults to true.", required: false),
                                        CommandField("playlist_names", "array", "Only these playlists. Omit for all.", required: false, items: ["type": "string"])
                                      ]), outputSchema: CommandField.structure([
                                        CommandField("services", "integer", "Services made."), CommandField("presentations", "integer", "Presentations brought over."),
                                        CommandField("timers", "integer", "Timers made."), CommandField("messages", "integer", "Messages made."),
                                        CommandField("skipped", "array", "Items that could not be read.", items: ["type": "string"])
                                      ])) { [self] args in try await importAll(args) }
    }

    func status() -> JSONRecord {
        var result: JSONRecord = ["following": store?.showSetup.proPresenter.followEnabled ?? false, "connected": connected]
        result["presentation"] = presentation
        result["slide_index"] = slideIndex
        result["slide_text"] = slideText
        result["issue"] = issue
        return result
    }

    /// Starts or stops following to match the settings.
    func apply(_ link: ProPresenterLink) {
        if link.followEnabled, task == nil {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.poll()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        } else if !link.followEnabled, let running = task {
            running.cancel()
            task = nil
            connected = false
        }
    }

    private var base: URL? {
        guard let link = store?.showSetup.proPresenter else { return nil }
        return URL(string: "http://\(link.host):\(link.port)/")
    }

    private func get(_ path: String) async throws -> Any {
        guard let base, let url = URL(string: path, relativeTo: base) else { throw StudioError("Set ProPresenter's address with set_propresenter_link.") }
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "GET"
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StudioError("ProPresenter answered \( (response as? HTTPURLResponse)?.statusCode ?? 0) for \(path).") }
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch let error as StudioError { throw error }
        catch { throw StudioError("ProPresenter did not answer at \(base.host ?? ""):\(base.port ?? 0). Turn on Network in ProPresenter's settings and check the port.") }
    }

    private func poll() async {
        guard let store else { return }
        do {
            let index = try await get("v1/presentation/slide_index") as? JSONRecord
            let active = try await get("v1/presentation/active") as? JSONRecord
            let status = try await get("v1/status/slide") as? JSONRecord
            connected = true
            issue = nil
            let presentationRecord = active?["presentation"] as? JSONRecord
            let name = ((presentationRecord?["id"] as? JSONRecord)?["name"] as? String)
            let slide = ((index?["presentation_index"] as? JSONRecord)?["index"] as? NSNumber)?.intValue
            let text = ((status?["current"] as? JSONRecord)?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            presentation = name
            slideIndex = slide
            slideText = text
            let key = "\(name ?? "")#\(slide ?? -1)#\(text ?? "")"
            guard key != lastShown else { return }
            lastShown = key
            try ThisMac.$only.withValue(true) { try follow(name: name, index: slide, text: text, store: store) }
        } catch {
            connected = false
            issue = error.localizedDescription
        }
    }

    /// Puts the same song and slide up here when the library has the song, or its words in this app's theme.
    private func follow(name: String?, index: Int?, text: String?, store: StudioStore) throws {
        let link = store.showSetup.proPresenter
        let outputs = link.outputIDs.isEmpty ? store.session.serviceFollowerIDs : link.outputIDs
        guard let text, !text.isEmpty else {
            for id in outputs { _ = try? store.perform("clear_output_channel", ["output_id": id, "channel": "slide"]) }
            return
        }
        let items = store.service.items + store.savedPresentations.map(\.item)
        if let name, let item = items.first(where: { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }),
           store.service.items.contains(where: { $0.id == item.id }), let index, item.slides.indices.contains(index) {
            for id in outputs { _ = try? store.perform("show_slide", ["slide_id": item.slides[index].id, "output_id": id]) }
            return
        }
        guard link.showUnmatchedText else { return }
        try store.perform("show_text_slide", ["text": text, "output_ids": outputs, "title": name ?? "ProPresenter"])
    }

    // MARK: Bringing a church over

    private func importAll(_ args: JSONRecord) async throws -> JSONRecord {
        guard let store else { throw StudioError("Open Screens first.") }
        var made = (services: 0, presentations: 0, timers: 0, messages: 0)
        var skipped: [String] = []
        if args["timers"] as? Bool ?? true, let timers = try? await get("v1/timers") as? [JSONRecord] {
            for timer in timers {
                let name = ((timer["id"] as? JSONRecord)?["name"] as? String) ?? "Timer"
                guard !store.showSetup.timers.contains(where: { $0.name == name }) else { continue }
                var call: JSONRecord = ["name": name, "overrun": timer["allows_overrun"] as? Bool ?? false]
                if let countdown = timer["countdown"] as? JSONRecord, let duration = (countdown["duration"] as? NSNumber)?.doubleValue {
                    call["kind"] = "countdown"; call["duration_seconds"] = duration
                } else if let time = timer["count_down_to_time"] as? JSONRecord, let seconds = (time["time_of_day"] as? NSNumber)?.intValue {
                    call["kind"] = "countdown_to_time"; call["target_time"] = String(format: "%02d:%02d", seconds / 3600 % 24, seconds / 60 % 60)
                } else if timer["elapsed"] != nil {
                    call["kind"] = "elapsed"
                }
                if (try? store.perform("create_timer", call)) != nil { made.timers += 1 }
            }
        }
        if args["messages"] as? Bool ?? true, let messages = try? await get("v1/messages") as? [JSONRecord] {
            for message in messages {
                let name = ((message["id"] as? JSONRecord)?["name"] as? String) ?? "Message"
                guard let template = message["message"] as? String, !template.isEmpty, !store.showSetup.messages.contains(where: { $0.name == name }) else { continue }
                if (try? store.perform("create_message", ["name": name, "template": template])) != nil { made.messages += 1 }
            }
        }
        if args["playlists"] as? Bool ?? true, let playlists = try? await get("v1/playlists") as? [JSONRecord] {
            let wanted = args["playlist_names"] as? [String]
            for playlist in Self.flatten(playlists) {
                let id = playlist["id"] as? JSONRecord
                let name = id?["name"] as? String ?? "Playlist"
                guard wanted.map({ $0.contains(name) }) ?? true, let uuid = id?["uuid"] as? String,
                      let contents = try? await get("v1/playlist/\(uuid)") as? JSONRecord,
                      let entries = contents["items"] as? [JSONRecord] else { continue }
                var items: [JSONRecord] = []
                var section = "Service"
                for entry in entries {
                    let entryID = entry["id"] as? JSONRecord
                    let title = entryID?["name"] as? String ?? "Item"
                    switch entry["type"] as? String {
                    case "header": section = title
                    case "presentation":
                        guard let uuid = (entry["presentation_info"] as? JSONRecord)?["presentation_uuid"] as? String ?? entryID?["uuid"] as? String,
                              let presentation = try? await get("v1/presentation/\(uuid)") as? JSONRecord,
                              let item = Self.item(from: presentation, title: title, section: section) else { skipped.append(title); continue }
                        items.append(item)
                        made.presentations += 1
                    default: skipped.append(title)
                    }
                }
                guard !items.isEmpty else { continue }
                let document: JSONRecord = ["version": 1, "title": name, "items": items]
                if (try? store.perform("import_service", ["document": document])) != nil { made.services += 1 } else { skipped.append(name) }
            }
        }
        ShowAutomation.shared.log("ProPresenter", "Brought over \(made.services) services, \(made.presentations) presentations, \(made.timers) timers and \(made.messages) messages.", ok: true)
        return ["services": made.services, "presentations": made.presentations, "timers": made.timers, "messages": made.messages, "skipped": skipped]
    }

    private static func flatten(_ playlists: [JSONRecord]) -> [JSONRecord] {
        playlists.flatMap { playlist -> [JSONRecord] in
            if playlist["field_type"] as? String == "group" || playlist["children"] != nil { return flatten(playlist["children"] as? [JSONRecord] ?? []) }
            return [playlist]
        }
    }

    /// A presentation from ProPresenter's API as a Screens presentation document, with its groups as sections.
    static func item(from record: JSONRecord, title: String, section: String) -> JSONRecord? {
        let presentation = record["presentation"] as? JSONRecord ?? record
        let groups = presentation["groups"] as? [JSONRecord] ?? []
        var slides: [JSONRecord] = []
        var sections: [JSONRecord] = []
        for group in groups {
            let name = group["name"] as? String ?? "Slides"
            let sectionID = UUID().uuidString
            var color = SongSection.color(for: name)
            if let rgb = group["color"] as? JSONRecord, let r = (rgb["red"] as? NSNumber)?.doubleValue, let g = (rgb["green"] as? NSNumber)?.doubleValue, let b = (rgb["blue"] as? NSNumber)?.doubleValue {
                color = String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
            }
            sections.append(["id": sectionID, "name": name, "color": color])
            for (number, slide) in (group["slides"] as? [JSONRecord] ?? []).enumerated() {
                let text = slide["text"] as? String ?? ""
                var record: JSONRecord = ["id": UUID().uuidString, "label": number == 0 ? name : (slide["label"] as? String ?? name), "theme": "ink",
                                          "objects": text.isEmpty ? [] : [["id": UUID().uuidString, "text": text, "x": 0.5, "y": 0.5, "z": 0, "color": "#FFFFFF",
                                                                           "font_size": 72, "typeface": "sans", "animation": "none", "duration": 0.5]],
                                          "triggersTheme": false, "groupID": sectionID]
                if let notes = slide["notes"] as? String, !notes.isEmpty { record["stageNotes"] = notes }
                slides.append(record)
            }
        }
        guard !slides.isEmpty else { return nil }
        let isSong = sections.contains { SongSection.looksLikeSection($0["name"] as? String ?? "") }
        return ["id": UUID().uuidString, "title": title, "section": section, "kind": isSong ? "song" : "message", "slides": slides, "sections": sections]
    }
}
