import Combine
import Foundation

/// Moves a church from ProPresenter to Screens with one button in Settings › Import, or one command: its library, playlists,
/// media, music, themes, props, stage layouts, timers, messages, groups and labels. It is one step on the Undo list.
@MainActor
final class ProPresenterMove: ObservableObject {
    static let shared = ProPresenterMove()

    enum Status: String, CaseIterable { case idle, moving, finished, cancelled, failed }

    @Published private(set) var status = Status.idle
    /// What ProPresenter has on this Mac, for the page. Nil when its folder isn't in the usual place.
    @Published private(set) var found: ProPresenterFolder.Contents?
    @Published private(set) var looked = false
    @Published private(set) var progress = 0.0
    @Published private(set) var doing = ""
    @Published private(set) var issue: String?
    @Published private(set) var report: Report?
    private var work: Task<Void, Never>?

    struct Report: Equatable {
        var counts: [ProPresenterFolder.Part: Int]
        var alreadyHere: Int
        var problems: [ProPresenterFolder.Problem]

        /// Such as "Moved 210 presentations, 34 services and 6 timers."
        var words: String {
            let parts = ProPresenterFolder.Part.allCases.compactMap { part in counts[part].flatMap { $0 > 0 ? part.words($0) : nil } }
            if parts.isEmpty { return alreadyHere > 0 ? "Everything was already here." : "There was nothing to move." }
            return "Moved " + parts.formatted(.list(type: .and)) + "."
        }
    }

    // MARK: Commands

    func register(in store: StudioStore) {
        let path = CommandField("path", "string", "Full path of the ProPresenter folder. Omit to use the one ProPresenter uses on this Mac.", required: false)
        let names: JSONRecord = ["type": "string"]
        let state = CommandField.structure([
            CommandField("status", "string", "Whether a move is running, or how the last one ended.", choices: Status.allCases.map(\.rawValue)),
            CommandField("progress", "number", "How far along it is, 0 to 1.", min: 0, max: 1),
            CommandField("doing", "string", "What it is working on.", required: false),
            CommandField("summary", "string", "What was moved, in words.", required: false),
            CommandField("moved", "object", "How many of each thing were added, by the names bring uses.", required: false),
            CommandField("already_here", "integer", "Things left as they are because an earlier move brought them.", required: false),
            CommandField("problems", "array", "What couldn't be moved: each reason with what to do, and the names it applies to.", required: false, items: ["type": "object"]),
            CommandField("issue", "string", "Why the move failed.", required: false)
        ])
        store.registerNativeAsyncTool(name: "find_propresenter", description: "See what ProPresenter has on this Mac without bringing anything over: its libraries, playlists, media, music, themes, timers, messages, props (overlays) and stage layouts. ProPresenter doesn't need to be open. Settings › Import shows the same.",
                                      inputs: CommandField.structure([path]), outputSchema: CommandField.structure([
                                        CommandField("found", "boolean", "A ProPresenter folder was found."), CommandField("folder", "string", "Where it is.", required: false),
                                        CommandField("presentations", "integer", "Presentations in every library.", required: false),
                                        CommandField("libraries", "array", "Each library's name and how many presentations it has.", required: false, items: ["type": "object"]),
                                        CommandField("playlists", "array", "Playlists, which become services.", required: false, items: names),
                                        CommandField("media_playlists", "array", "Media playlists, which become folders in the Media bin.", required: false, items: names),
                                        CommandField("music_playlists", "array", "Audio playlists.", required: false, items: names),
                                        CommandField("media_files", "integer", "Images, videos and audio files.", required: false), CommandField("media_bytes", "integer", "Their size.", required: false),
                                        CommandField("themes", "array", "Themes, which become galleries.", required: false, items: names),
                                        CommandField("timers", "integer", "Timers.", required: false), CommandField("messages", "integer", "Messages.", required: false),
                                        CommandField("overlays", "integer", "Props.", required: false), CommandField("stage_layouts", "integer", "Stage layouts.", required: false)
                                      ]), readOnly: true) { [self] args in
            let contents = try await look(at: args["path"] as? String)
            return contents?.record ?? ["found": false]
        }
        store.registerNativeTool(name: "read_propresenter_presentation", description: "Read one ProPresenter 7 presentation file without bringing it over: its slides' words, sections, arrangements and credits. import_files brings it into the service or the library.",
                                 inputs: CommandField.structure([CommandField("path", "string", "Full path of a .pro file.")]),
                                 outputSchema: CommandField.structure([CommandField("item", "object", "The presentation as get_presentation gives one.")]), readOnly: true) { args in
            let file = URL(fileURLWithPath: ((args["path"] as? String ?? "") as NSString).expandingTildeInPath)
            guard let data = try? Data(contentsOf: file) else { throw StudioError("That file can't be read on this computer.") }
            return ["item": try StudioJSON.dictionary(ProPresenterFiles.presentation(data, title: file.deletingPathExtension().lastPathComponent) { _ in nil }.item)]
        }
        store.registerNativeTool(name: "move_from_propresenter", description: "Move everything Screens supports from ProPresenter in one step, as Move from ProPresenter in Settings › Import does: presentations go to the library with their sections, arrangements, look and media; playlists become services; media playlists become folders in the Media bin, with the files copied into Screens' own folder; audio playlists, themes, props, stage layouts, timers, messages, groups and labels come too. ProPresenter doesn't need to be open and its files are never changed. Moving again adds only what is new. It returns at once; read get_propresenter_move for how it is going. undo takes the whole move back.",
                                 inputs: CommandField.structure([
                                    path,
                                    CommandField("bring", "array", "Only these. Omit for everything.", required: false, items: ["type": "string", "enum": ProPresenterFolder.Part.allCases.map(\.rawValue)]),
                                    CommandField("library_names", "array", "Only these ProPresenter libraries, for library.", required: false, items: names),
                                    CommandField("playlist_names", "array", "Only these playlists, for playlists.", required: false, items: names),
                                    CommandField("replace", "boolean", "Bring things moved before again, over the copies in Screens and any changes made to them. Defaults to false.", required: false)
                                 ]), outputSchema: state) { [self] args in
            try start(args, in: store)
            return record
        }
        store.registerNativeTool(name: "get_propresenter_move", description: "Read how a move from ProPresenter is going, what it brought over and what it couldn't, as Settings › Import shows it.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeTool(name: "cancel_propresenter_move", description: "Stop a move from ProPresenter while it runs. Nothing is added to the library and the media it copied is removed.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            guard status == .moving else { throw StudioError("Nothing is being moved.") }
            work?.cancel()
            doing = "Stopping"
            return record
        }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["status": status.rawValue, "progress": progress]
        if status == .moving { result["doing"] = doing }
        if let report {
            result["summary"] = report.words
            result["moved"] = Dictionary(uniqueKeysWithValues: report.counts.map { ($0.key.rawValue, $0.value) })
            result["already_here"] = report.alreadyHere
            result["problems"] = report.problems.map(\.record)
        }
        result["issue"] = issue
        return result
    }

    // MARK: Looking

    private nonisolated static func folder(_ path: String?) throws -> ProPresenterFolder? {
        try path.map { try ProPresenterFolder(at: URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)) } ?? ProPresenterFolder.usual()
    }

    private func look(at path: String?) async throws -> ProPresenterFolder.Contents? {
        try await Task.detached(priority: .userInitiated) { try Self.folder(path)?.contents() }.value
    }

    /// Counts what is there for the page, each time it opens.
    func refresh() async {
        do { found = try await look(at: nil) } catch { found = nil; if status == .idle { issue = error.localizedDescription } }
        looked = true
    }

    // MARK: Moving

    private func start(_ args: JSONRecord, in store: StudioStore) throws {
        guard status != .moving else { throw StudioError("Screens is already moving from ProPresenter. Read get_propresenter_move for how it is going.") }
        guard let folder = try Self.folder(args["path"] as? String) else {
            throw StudioError("ProPresenter isn't on this computer, or its folder is somewhere else. Choose its folder, usually ProPresenter in Documents.")
        }
        var request = ProPresenterFolder.Request()
        if let bring = args["bring"] as? [String] { request.parts = Set(bring.compactMap(ProPresenterFolder.Part.init(rawValue:))) }
        request.libraries = (args["library_names"] as? [String]).map(Set.init)
        request.playlists = (args["playlist_names"] as? [String]).map(Set.init)
        request.replaces = args["replace"] as? Bool ?? false
        status = .moving
        progress = 0
        doing = "Looking at ProPresenter"
        issue = nil
        report = nil
        let known = ProPresenterFolder.Known(store.session), source = store.commandSource
        let media = ProPresenterMedia(root: folder.url, destination: LibraryPaths.media)
        let reading = Task.detached(priority: .userInitiated) { [request] in
            var shown = 0.0
            return try folder.read(request, known: known, media: media, mediaFolder: LibraryPaths.media, musicFolder: LibraryPaths.music) { done, words in
                // The page needs a few updates a second, not one for every file.
                let now = Date().timeIntervalSinceReferenceDate
                guard now - shown > 0.1 else { return }
                shown = now
                Task { @MainActor in self.show(done, words) }
            }
        }
        work = Task {
            do {
                let haul = try await withTaskCancellationHandler { try await reading.value } onCancel: { reading.cancel() }
                try Task.checkCancellation()
                let previous = store.commandSource
                store.commandSource = source
                defer { store.commandSource = previous }
                try store.edit("Move from ProPresenter") { Self.add(haul, to: &$0, replacing: request.replaces) }
                report = Report(counts: haul.counts, alreadyHere: haul.alreadyHere, problems: haul.problems)
                finish(.finished)
                ShowAutomation.shared.log("import", report?.words ?? "", ok: haul.problems.isEmpty)
            } catch {
                media.undo()
                if error is CancellationError { finish(.cancelled) } else {
                    issue = error.localizedDescription
                    finish(.failed)
                }
            }
        }
    }

    private func show(_ done: Double, _ words: String) {
        guard status == .moving, work?.isCancelled != true else { return }
        progress = max(progress, done)
        doing = words
    }

    private func finish(_ next: Status) {
        status = next
        progress = next == .finished ? 1 : 0
        doing = ""
        work = nil
    }

    /// Adds what was read to the library. The service that is open stays open.
    private static func add(_ haul: ProPresenterFolder.Haul, to session: inout StudioSession, replacing: Bool) {
        func merge<T: Identifiable>(_ new: [T], into old: inout [T]) where T.ID == String {
            let places = Dictionary(old.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            for item in new {
                if let index = places[item.id] { if replacing { old[index] = item } } else { old.append(item) }
            }
        }
        func merge<T: Identifiable>(_ new: [T], into old: inout [T]?) where T.ID == String {
            guard !new.isEmpty else { return }
            var items = old ?? []
            merge(new, into: &items)
            old = items
        }
        merge(haul.presentations, into: &session.savedPresentations)
        let open = session.service.id
        if replacing, let again = haul.services.first(where: { $0.id == open }) { session.service = again }
        merge(haul.services.filter { $0.id != open }, into: &session.archivedServices)

        if !haul.layouts.isEmpty {
            haul.galleries.forEach { session.ensureGallery($0) }
            if !haul.overlays.isEmpty { session.ensureGallery(ShowGalleries.overlays) }
            session.ensureGallery(ShowGalleries.stage)
            var layouts = session.availablePresentationThemes
            merge(haul.layouts, into: &layouts)
            session.presentationThemeLibrary = layouts
        }

        var show = session.showSetup
        merge(haul.mediaFolders, into: &show.mediaFolders)
        merge(haul.tracks, into: &show.audio.tracks)
        merge(haul.musicPlaylists, into: &show.musicPlaylists)
        merge(haul.overlays, into: &show.overlays)
        merge(haul.timers, into: &show.timers)
        merge(haul.messages, into: &show.messages)
        // A key goes to one section, so one that is taken stays where it is.
        var keys = Set(show.sectionsAndLabels.sections.compactMap(\.hotKey))
        for var section in haul.sections {
            if let key = section.hotKey, !keys.insert(key).inserted { section.hotKey = nil }
            show.sectionsAndLabels.sections.append(section)
        }
        show.sectionsAndLabels.labels += haul.labels
        for folder in haul.serviceFolders {
            if let index = show.serviceFolders.firstIndex(where: { $0.name.matchesName(folder.name) }) {
                show.serviceFolders[index].itemIDs += folder.ids.filter { !show.serviceFolders[index].itemIDs.contains($0) }
            } else { show.serviceFolders.append(ShowGroup(name: folder.name, itemIDs: folder.ids)) }
        }
        session.showSetup = show
    }

    // MARK: One file

    /// Brings one ProPresenter 7 presentation into the open service or the library, with its look and media. Videos play
    /// from where they are.
    static func importFile(_ file: URL, to destination: String, section: String?, store: StudioStore) async throws -> JSONRecord {
        let title = file.deletingPathExtension().lastPathComponent
        let found = try await Task.detached(priority: .userInitiated) {
            let folder = try? ProPresenterFolder(at: file.deletingLastPathComponent())
            let media = ProPresenterMedia(root: folder?.url, destination: nil)
            let found = try ProPresenterFiles.presentation(Data(contentsOf: file), title: title, media: media.asset)
            // Music joins the library only in a whole move.
            var item = found.item
            found.sounds.forEach { item.removeTrack(ProPresenterFiles.trackID($0)) }
            return (item: item, media: found.media, missing: media.missing + media.unusable + found.sounds.map(\.name))
        }.value
        var item = found.item
        item.section = section ?? store.service.items.last?.section ?? (item.kind == .song ? "Worship" : "Service")
        var result: JSONRecord = ["title": title, "slides": item.slides.count]
        if !found.missing.isEmpty { result["missing_media"] = found.missing }
        let entry = LibraryPresentation(sourceServiceID: "import", item: item, media: found.media)
        try store.edit("Import: " + title) { session in
            if destination == "library" { session.savedPresentations = (session.savedPresentations ?? []) + [entry] }
            else {
                let known = Set(session.service.media.map(\.id))
                session.service.media += found.media.filter { !known.contains($0.id) }
                session.appendPresentation(item)
            }
        }
        result[destination == "library" ? "presentation_id" : "item_id"] = destination == "library" ? entry.id : item.id
        return result
    }
}
