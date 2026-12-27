import Foundation

/// Splits a library into the separate records a cloud workspace keeps, and puts records from the workspace back
/// into a library. Each service, presentation, layout, gallery, Look, output and show feature is its own record,
/// so two people editing different things never collide. A record carries each media file's name and ID but
/// not its bytes: those travel separately through media sync (CloudMedia), and are filled back in from this
/// computer's library or the copy media sync downloaded.
enum WorkspaceRecords {
    /// Record names mapped to their JSON text, with keys sorted so the same content always reads the same.
    typealias Records = [String: String]

    /// Show settings that belong to one computer. Its folders never leave it. The rest go in records of that computer's own,
    /// so it can be set up from anywhere and no other computer ever takes them as its own.
    static let computerShowFields = Set(ComputerSetups.fields + ["library", "mediaFolders", "computers"])

    /// A record of one computer's own settings: show:computer/<computer ID>/<field>. The name starts as other show settings
    /// do because versions of Screens from before these leave show settings they don't know alone.
    private static let computerPrefix = "show:computer/"
    private static func computerKey(_ id: String, _ field: String) -> String { "\(computerPrefix)\(id)/\(field)" }
    static func belongs(_ key: String, to computer: String?) -> Bool { computer.map { key.hasPrefix(computerKey($0, "")) } ?? false }

    /// Records that may be removed when they disappear from a library. Show settings and lists are always sent whole, so a
    /// newer version of Screens adding a record never has it removed by an older one.
    static func deletable(_ key: String) -> Bool {
        ["service:", "presentation:", "theme:", "gallery:", "look:", "output:", "track:", computerPrefix].contains { key.hasPrefix($0) }
    }

    /// One blank service, with a library's displays, Looks and themes to start from.
    static func empty(named title: String, from session: StudioSession) -> StudioSession {
        var empty = session.persisted()
        empty.service = ServicePlan(scheduledDate: nil, title: title, items: [])
        empty.archivedServices = nil
        empty.savedPresentations = nil
        empty.showSetup.audio.tracks = []
        empty.showSetup.musicPlaylists = []
        empty.showSetup.computers = [:]
        empty.repairSelection()
        return empty
    }

    static func make(from session: StudioSession) throws -> Records {
        var library = session.persisted()
        library.presentationThemeLibrary = library.availablePresentationThemes
        library.themeGalleryLibrary = library.availableThemeGalleries
        library.show = library.showSetup
        let root = try object(library)
        var records = Records()
        func add(_ key: String, _ value: Any) throws { records[key] = try canonical(stripMedia(value)) }
        func collection(_ field: String, _ prefix: String, ordered: Bool) throws {
            let entries = root[field] as? [JSONRecord] ?? []
            for entry in entries { if let id = entry["id"] as? String { try add("\(prefix):\(id)", entry) } }
            if ordered { try add("order:\(prefix)", entries.compactMap { $0["id"] as? String }) }
        }
        for service in [root["service"] as? JSONRecord].compactMap({ $0 }) + (root["archivedServices"] as? [JSONRecord] ?? []) {
            if let id = service["id"] as? String { try add("service:\(id)", service) }
        }
        try collection("savedPresentations", "presentation", ordered: true)
        try collection("presentationThemeLibrary", "theme", ordered: true)
        try collection("themeGalleryLibrary", "gallery", ordered: true)
        try collection("savedLooks", "look", ordered: true)
        let outputs = (root["outputs"] as? [JSONRecord] ?? []).map { output in
            output.filter { ["id", "name", "look", "assignedScreen", "computer"].contains($0.key) }
        }
        for output in outputs { if let id = output["id"] as? String { try add("output:\(id)", output) } }
        try add("order:output", outputs.compactMap { $0["id"] as? String })
        // The music library sits among this computer's audio settings, but belongs to the workspace as its playlists do.
        // Where each file is on this Mac stays here.
        for var track in library.showSetup.audio.tracks {
            track.fileType = track.kind.isEmpty ? nil : track.kind
            track.path = ""
            try add("track:\(track.id)", object(track))
        }
        try add("order:track", library.showSetup.audio.tracks.map(\.id))
        for (field, value) in root["show"] as? JSONRecord ?? [:] where !computerShowFields.contains(field) {
            try add("show:\(field)", value)
        }
        let others = (root["show"] as? JSONRecord)?["computers"] as? [String: JSONRecord] ?? [:]
        for (id, setup) in others where id != ComputerSetups.thisComputer {
            for (field, value) in setup { try add(computerKey(id, field), value) }
        }
        if let id = ComputerSetups.thisComputer {
            for (field, value) in try ComputerSetups.own(of: library.showSetup) { try add(computerKey(id, field), value) }
            try add(computerKey(id, ComputerSetups.devices), ComputerSetups.devicesHere)
            // What waited for this computer is done as it arrives.
            try add(computerKey(id, ComputerSetups.waiting), [Any]())
        }
        return records
    }

    /// Puts the workspace's records into the library and returns it. What is live, the open service when it still
    /// exists, and everything that belongs to this computer stay as they are.
    ///
    /// `trackPaths` says where music files are on this computer, for tracks the session doesn't have open now.
    static func apply(_ records: Records, to session: StudioSession, trackPaths: [String: String] = [:]) throws -> StudioSession {
        let local = try object(session.persisted())
        var media: [String: String] = [:]
        collectMedia(local, into: &media)
        func value(_ key: String) throws -> Any? {
            guard let text = records[key], let data = text.data(using: .utf8) else { return nil }
            return restoreMedia(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed), from: media)
        }
        func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
            do {
                return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed))
            } catch let DecodingError.dataCorrupted(context), let DecodingError.keyNotFound(_, context),
                    let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
                let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
                throw StudioError("\(T.self) at \(path.isEmpty ? "the top" : path): \(context.debugDescription)")
            }
        }
        func ordered<T: Decodable & Identifiable>(_ prefix: String, _ type: T.Type) throws -> [T]? where T.ID == String {
            let keys = records.keys.filter { $0.hasPrefix(prefix + ":") }
            guard !keys.isEmpty else { return nil }
            var items: [T] = []
            for key in keys { if let entry = try value(key) { items.append(try decode(type, entry)) } }
            let order = (try value("order:\(prefix)") as? [String]) ?? []
            return items.sorted { (order.firstIndex(of: $0.id) ?? .max, $0.id) < (order.firstIndex(of: $1.id) ?? .max, $1.id) }
        }

        var next = session
        var services: [ServicePlan] = []
        for key in records.keys where key.hasPrefix("service:") {
            if let entry = try value(key) { services.append(try decode(ServicePlan.self, entry)) }
        }
        if !services.isEmpty {
            services.sort { ($0.scheduledDate ?? "9999", $0.title, $0.id) < ($1.scheduledDate ?? "9999", $1.title, $1.id) }
            let open = services.first { $0.id == session.service.id } ?? services[0]
            next.service = open
            let archived = services.filter { $0.id != open.id }
            next.archivedServices = archived.isEmpty ? nil : archived
        }
        if let presentations = try ordered("presentation", LibraryPresentation.self) { next.savedPresentations = presentations }
        if let themes = try ordered("theme", PresentationTheme.self) { next.presentationThemeLibrary = themes }
        if let galleries = try ordered("gallery", PresentationThemeGallery.self) { next.themeGalleryLibrary = galleries }
        if let looks = try ordered("look", DisplayLookPreset.self) { next.savedLooks = looks }

        let outputKeys = records.keys.filter { $0.hasPrefix("output:") }
        if !outputKeys.isEmpty {
            let order = (try value("order:output") as? [String]) ?? []
            var outputs: [StudioOutput] = []
            for key in outputKeys {
                guard let entry = try value(key) as? JSONRecord, let id = entry["id"] as? String else { continue }
                let setup = try decode(OutputSetup.self, entry)
                var output = session.outputs.first { $0.id == id } ?? StudioOutput(id: id, name: setup.name)
                output.name = setup.name
                output.look = setup.look
                output.assignedScreen = setup.assignedScreen
                output.computer = setup.computer
                outputs.append(output)
            }
            next.outputs = outputs.sorted { (order.firstIndex(of: $0.id) ?? .max, $0.id) < (order.firstIndex(of: $1.id) ?? .max, $1.id) }
        }

        let showKeys = records.keys.filter { $0.hasPrefix("show:") }
        if !showKeys.isEmpty {
            let localShow = local["show"] as? JSONRecord
            var show = try localShow ?? object(session.showSetup)
            var others: [String: JSONRecord] = [:], waiting: [JSONRecord] = []
            for key in showKeys {
                guard key.hasPrefix(computerPrefix) else { show[String(key.dropFirst(5))] = try value(key); continue }
                let parts = key.dropFirst(computerPrefix.count).split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2, let entry = try value(key) else { continue }
                if parts[0] != ComputerSetups.thisComputer { others[parts[0], default: [:]][parts[1]] = entry }
                else if parts[1] == ComputerSetups.waiting { waiting = entry as? [JSONRecord] ?? [] }
                else if ComputerSetups.fields.contains(parts[1]) { show[parts[1]] = entry }
            }
            show["computers"] = others
            next.show = try decode(ShowSetup.self, show)
            // This computer's sound settings come without the music, which has records of its own.
            next.showSetup.audio.tracks = session.showSetup.audio.tracks
            ComputerSetups.runWaiting(waiting, in: &next)
        }
        // A workspace from before music synced has no order of tracks, and leaves the library here as it is.
        if records["order:track"] != nil {
            let here = Dictionary(session.showSetup.audio.tracks.map { ($0.id, $0.path) }) { first, _ in first }
            next.showSetup.audio.tracks = try (ordered("track", MusicTrack.self) ?? []).map { track in
                var track = track
                track.path = [here[track.id], trackPaths[track.id]].compactMap { $0 }.first { !$0.isEmpty } ?? ""
                return track
            }
        }
        return next
    }

    // MARK: Media

    /// Keeps only the music a workspace's playlists and timelines use. For a workspace from before music synced, so
    /// opening it never carries another library's music into it.
    static func keepUsedMusic(_ session: inout StudioSession) {
        let items = session.service.items + (session.archivedServices ?? []).flatMap(\.items) + (session.savedPresentations ?? []).map(\.item)
        let used = Set(session.showSetup.musicPlaylists.flatMap(\.trackIDs) + items.compactMap { $0.timing?.audio?.trackID })
        session.showSetup.audio.tracks.removeAll { !used.contains($0.id) }
    }

    /// Every image, video and audio file in the library once, preferring the copy that has its bytes, for media sync.
    static func mediaAssets(in session: StudioSession) throws -> [MediaAsset] {
        var found: [String: MediaAsset] = [:]
        var order: [String] = []
        func collect<T: Encodable>(_ value: T) throws {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
            _ = StudioSession.visitMedia(object) { media in
                guard let id = media["id"] as? String,
                      let data = try? JSONSerialization.data(withJSONObject: media),
                      let asset = try? JSONDecoder().decode(MediaAsset.self, from: data) else { return }
                if let existing = found[id] {
                    if existing.data.isEmpty && existing.path == nil && (!asset.data.isEmpty || asset.path != nil) { found[id] = asset }
                } else {
                    found[id] = asset
                    order.append(id)
                }
            }
        }
        try collect(session.service)
        try collect(session.archivedServices ?? [])
        try collect(session.savedPresentations ?? [])
        try collect(session.presentationThemeLibrary ?? [])
        if let logo = session.showSetup.logo { try collect(logo) }
        return order.compactMap { found[$0] } + session.showSetup.audio.tracks.map(\.asset)
    }

    /// Fills in images and videos from another computer that media sync has since downloaded.
    static func fillDownloadedMedia(_ session: inout StudioSession) throws {
        try session.changeMediaCopies { media in
            guard media["cloudMissing"] as? Bool == true, (media["data"] as? String ?? "").isEmpty, media["path"] == nil,
                  let id = media["id"] as? String,
                  let data = CloudMediaCache.embeddableData(id: id, mimeType: media["mimeType"] as? String ?? "") else { return false }
            media["data"] = data.base64EncodedString()
            media["cloudMissing"] = nil
            return true
        }
    }

    // MARK: JSON

    private struct OutputSetup: Decodable {
        var name: String
        var look: OutputLook?
        var assignedScreen: String?
        var computer: String?
    }

    static func object<T: Encodable>(_ value: T) throws -> JSONRecord {
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? JSONRecord else {
            throw StudioError("The library could not be read for syncing.")
        }
        return object
    }

    static func canonical(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    /// An image or video is any object with a MIME type and data. Its bytes are left out of the record.
    private static func isMedia(_ object: JSONRecord) -> Bool { object["mimeType"] is String && object["data"] is String }

    static func stripMedia(_ value: Any) -> Any {
        if var object = value as? JSONRecord {
            if isMedia(object) {
                object["data"] = ""
                object["cloudMissing"] = nil
            }
            return object.mapValues(stripMedia)
        }
        if let array = value as? [Any] { return array.map(stripMedia) }
        return value
    }

    private static func collectMedia(_ value: Any, into media: inout [String: String]) {
        if let object = value as? JSONRecord {
            if isMedia(object), let id = object["id"] as? String, let data = object["data"] as? String, !data.isEmpty { media[id] = data }
            for child in object.values { collectMedia(child, into: &media) }
        } else if let array = value as? [Any] {
            for child in array { collectMedia(child, into: &media) }
        }
    }

    private static func restoreMedia(_ value: Any, from media: [String: String]) -> Any {
        if var object = value as? JSONRecord {
            if isMedia(object), (object["data"] as? String ?? "").isEmpty, object["path"] == nil, let id = object["id"] as? String {
                if let data = media[id] { object["data"] = data; object["cloudMissing"] = nil }
                else if let data = CloudMediaCache.embeddableData(id: id, mimeType: object["mimeType"] as? String ?? "") {
                    object["data"] = data.base64EncodedString()
                    object["cloudMissing"] = nil
                } else { object["cloudMissing"] = true }
            }
            return object.mapValues { restoreMedia($0, from: media) }
        }
        if let array = value as? [Any] { return array.map { restoreMedia($0, from: media) } }
        return value
    }
}
