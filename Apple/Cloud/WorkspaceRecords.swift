import Foundation

/// Splits a library into the separate records a cloud workspace keeps, and puts records from the workspace back
/// into a library. Each service, presentation, layout, gallery, Look, output and show feature is its own record,
/// so two people editing different things never collide. A record carries each photo's and video's name and ID but
/// not its bytes: those travel separately through media sync (CloudMedia), and are filled back in from this
/// computer's library or the copy media sync downloaded.
enum WorkspaceRecords {
    /// Record names mapped to their JSON text, with keys sorted so the same content always reads the same.
    typealias Records = [String: String]

    /// Show settings that belong to one computer's equipment and folders. They never leave the computer.
    static let computerShowFields: Set<String> = ["audio", "inputs", "control", "proPresenter", "band", "backups", "library", "mediaFolders", "outputSettings"]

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
            output.filter { ["id", "name", "look", "assignedScreen"].contains($0.key) }
        }
        for output in outputs { if let id = output["id"] as? String { try add("output:\(id)", output) } }
        try add("order:output", outputs.compactMap { $0["id"] as? String })
        for (field, value) in root["show"] as? JSONRecord ?? [:] where !computerShowFields.contains(field) {
            try add("show:\(field)", value)
        }
        return records
    }

    /// Puts the workspace's records into the library and returns it. What is live, the open service when it still
    /// exists, and everything that belongs to this computer stay as they are.
    static func apply(_ records: Records, to session: StudioSession) throws -> StudioSession {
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
                outputs.append(output)
            }
            next.outputs = outputs.sorted { (order.firstIndex(of: $0.id) ?? .max, $0.id) < (order.firstIndex(of: $1.id) ?? .max, $1.id) }
        }

        let showKeys = records.keys.filter { $0.hasPrefix("show:") }
        if !showKeys.isEmpty {
            let localShow = local["show"] as? JSONRecord
            var show = try localShow ?? object(session.showSetup)
            for key in showKeys { show[String(key.dropFirst(5))] = try value(key) }
            next.show = try decode(ShowSetup.self, show)
        }
        return next
    }

    // MARK: Media

    /// Every photo and video in the library once, preferring the copy that has its bytes, for media sync.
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
        return order.compactMap { found[$0] }
    }

    /// Fills in photos and videos from another computer that media sync has since downloaded.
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

    /// A photo or video is any object with a MIME type and data. Its bytes are left out of the record.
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
