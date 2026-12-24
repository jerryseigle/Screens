import Foundation
import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Encoded photo bytes are stored once per service. Slides refer to the stable asset ID.
struct MediaAsset: Identifiable, Codable, Equatable {
    static let maximumBytes = 12 * 1024 * 1024
    static let maximumMovieBytes = 64 * 1024 * 1024
    static let supportedMIMEs = ["image/jpeg", "image/png", "video/mp4", "video/quicktime"]
    var isMovie: Bool { mimeType.hasPrefix("video/") }

    static func decode(_ encoded: String, mime: String) -> Data? {
        let maximum = mime.hasPrefix("video/") ? maximumMovieBytes : maximumBytes
        guard supportedMIMEs.contains(mime), encoded.utf8.count <= (maximum + 2) / 3 * 4,
              let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= maximum else { return nil }
        return data
    }

    var movieURL: URL {
        // A video from another computer plays from the copy media sync downloaded.
        if cloudMissing == true, let copy = cloudCopy { return copy }
        if let path {
            if !FileManager.default.fileExists(atPath: path), let copy = cloudCopy { return copy }
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("screens-movie-" + id)
            .appendingPathExtension(mimeType == "video/quicktime" ? "mov" : "mp4")
    }

    func prepareMovie() throws {
        if cloudMissing == true {
            if cloudCopy != nil { return }
            throw StudioError("\(name) is on another computer in this workspace. It arrives here once media sync has copied it, or add the video on this computer to play it now.")
        }
        if let path {
            guard FileManager.default.fileExists(atPath: path) || cloudCopy != nil else { throw StudioError("\(name) cannot be found at \(path). Point it at its new place with relink_media.") }
            return
        }
        let url = movieURL
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
    }

    var id: String
    var name: String
    var mimeType: String
    var data: Data
    var transition: TransitionSpec?
    /// How it looks and plays as a background: fit, zoom, color, trim, speed and ending.
    var adjustments: MediaAdjustments?
    /// A video that stays where it is on this Mac and plays from there, for files too large to keep inside the
    /// service and for videos shown from a media folder. Its `data` is empty.
    var path: String?
    /// A photo or video added on another computer in the same cloud workspace that this computer doesn't have yet.
    /// It knows its name and where it is used; media sync fills in its picture once it is copied. Its `data` is empty.
    var cloudMissing: Bool?
    /// false keeps this photo or video out of the church's cloud storage, on the computers that already have it.
    /// Nil means it syncs, which is the default once media sync is on.
    var syncToCloud: Bool?

    var syncsToCloud: Bool { syncToCloud ?? true }
    var isLinked: Bool { path != nil }
    /// The copy media sync downloaded, for a video kept on another computer's drive.
    var cloudCopy: URL? { CloudMediaCache.cachedFile(id: id, mimeType: mimeType) }
    /// A linked video's file is where Screens expects it. Embedded media is always available.
    var isAvailable: Bool {
        if cloudMissing == true { return cloudCopy != nil }
        return path.map { FileManager.default.fileExists(atPath: $0) || cloudCopy != nil } ?? true
    }
    var byteCount: Int {
        guard let path else { return data.count }
        return ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber)?.intValue ?? 0
    }
    static let movieExtensions: [String: String] = ["mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime"]

    static func identifier(for data: Data) -> String {
        "photo-" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Linked videos are named from the place they were first linked, so the same file links once. The ID stays
    /// the same when the file is pointed at a new place, so slides keep finding it.
    static func linkedIdentifier(for path: String) -> String {
        "file-" + SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A video on this Mac, checked to be playable, ready to join the service without copying it in.
    static func linked(path rawPath: String, name: String?) throws -> MediaAsset {
        let path = (rawPath as NSString).expandingTildeInPath
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), !directory.boolValue else { throw StudioError("That video is not on this Mac.") }
        let url = URL(fileURLWithPath: path)
        guard let mime = movieExtensions[url.pathExtension.lowercased()] else { throw StudioError("Link an MP4, M4V or MOV video.") }
        try checkPlayable(url)
        let title = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return MediaAsset(id: linkedIdentifier(for: path), name: title.isEmpty ? url.deletingPathExtension().lastPathComponent : title, mimeType: mime, data: Data(), path: path)
    }

    static func checkPlayable(_ url: URL) throws {
        let asset = AVURLAsset(url: url)
        guard !asset.tracks(withMediaType: .video).isEmpty, asset.duration.seconds.isFinite, asset.duration.seconds > 0, asset.isPlayable else {
            throw StudioError("\(url.lastPathComponent) has no playable video track.")
        }
    }

    var summary: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name, "mimeType": mimeType, "byte_count": byteCount, "linked": isLinked, "available": isAvailable,
                                  "sync_to_cloud": syncsToCloud]
        result["path"] = path
        result["transition"] = transition?.record
        result["adjustments"] = adjustments?.record
        return result
    }

    func validateImage() throws {
        if cloudMissing == true {
            guard Self.supportedMIMEs.contains(mimeType), data.isEmpty, !id.isEmpty else { throw StudioError("An image from another computer is not valid.") }
            return
        }
        if path != nil {
            // A linked video is checked when it is linked. A file that has since moved still loads, so the service
            // opens and check_media can say where to point it.
            guard isMovie, Self.supportedMIMEs.contains(mimeType), data.isEmpty, id.hasPrefix("file-") else {
                throw StudioError("Only MP4 and MOV videos can stay on this Mac instead of inside the service.")
            }
            return
        }
        guard !data.isEmpty, data.count <= (isMovie ? Self.maximumMovieBytes : Self.maximumBytes) else {
            throw StudioError("Choose an image up to 12 MiB or a movie up to 64 MiB.")
        }
        // A video that began linked keeps its file- ID when a service file carries its bytes.
        guard id == Self.identifier(for: data) || (isMovie && id.hasPrefix("file-")) else {
            throw StudioError("The image data does not match its stored identifier. Import the original image again.")
        }
        if isMovie {
            guard Self.supportedMIMEs.contains(mimeType), data.count >= 12 else { throw StudioError("Choose a playable MP4 or MOV movie.") }
            try prepareMovie()
            let asset = AVURLAsset(url: movieURL)
            guard !asset.tracks(withMediaType: .video).isEmpty, asset.duration.seconds.isFinite,
                  asset.duration.seconds > 0, asset.isPlayable else { throw StudioError("This movie has no playable video track.") }
            return
        }
        guard let expected = ["image/jpeg": UTType.jpeg, "image/png": .png][mimeType],
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetType(source) as String? == expected.identifier,
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0, width.doubleValue * height.doubleValue <= 64_000_000 else {
            throw StudioError("Choose a valid single JPEG or PNG image up to 64 megapixels.")
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 8]
        guard CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw StudioError("The image data is incomplete.")
        }
    }
}

extension PresentationCommands {
    static let mediaID = CommandField("media_id", "string", "Stable image or video ID from list_media or import_media.")
    static let assetIdentity = [
        CommandField("id", "string", "Image ID: photo- followed by the lowercase SHA-256 digest of the original file bytes."),
        CommandField("name", "string", "Name in the media library."),
        CommandField("mimeType", "string", "Image or video file type.", choices: MediaAsset.supportedMIMEs),
        CommandField("transition", schema: transitionSpecSchema, required: false),
        CommandField("adjustments", "object", "How it looks and plays as a background. Change it with set_media_adjustments.", required: false)
    ]
    static let assetSummary = CommandField.structure(assetIdentity + [CommandField("byte_count", "integer", "File size."),
                                                                      CommandField("linked", "boolean", "The video stays on this Mac and plays from its place instead of being kept inside the service."),
                                                                      CommandField("available", "boolean", "The file can be found. A linked video that moved needs relink_media."),
                                                                      CommandField("sync_to_cloud", "boolean", "Goes to the church's cloud storage when media sync is on. Change it with set_media_cloud_sync."),
                                                                      CommandField("path", "string", "Where a linked video is on this Mac.", required: false)])
    static let assetDocument = CommandField.structure(assetIdentity + [CommandField("data", "string", "Base64 encoded file bytes. Empty for a linked video."),
                                                                       CommandField("path", "string", "Where a linked video is on this Mac.", required: false)])

    static let mediaCommands: [CommandDefinition] = [
        CommandDefinition("list_media", "List images and movies stored in this service. For the operator’s shelf including built-in designs, call get_media_browser.", [
            CommandField("query", "string", "Optional part of the file name.", required: false)
        ], result: CommandField.structure([CommandField("media", "array", "Matching files.", items: assetSummary)]), readOnly: true) { state, args in
            let query = args.string("query")
            return ["media": state.session.service.media.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }.map(\.summary)]
        },
        CommandDefinition("import_media", "Add a JPEG, PNG, MP4 or MOV file to this service without changing any slides. Existing identical files reuse the same asset ID.", [
            CommandField("name", "string", "Name in the media library."),
            CommandField("mime_type", "string", "MIME type of the original file.", choices: MediaAsset.supportedMIMEs),
            CommandField("data", "string", "Base64 file bytes. Photos up to 12 MiB and movies up to 64 MiB decoded.")
        ], result: CommandField.structure([mediaID]), draftEdit: true) { state, args in
            let name = args.string("name")
            try StudioValidation.name(name, "Image name")
            let encoded = args.string("data")
            guard let data = MediaAsset.decode(encoded, mime: args.string("mime_type")) else {
                throw StudioError("Provide a valid image up to 12 MiB or movie up to 64 MiB.")
            }
            let id = MediaAsset.identifier(for: data)
            if let index = state.session.service.media.firstIndex(where: { $0.data == data || $0.id == id }) {
                let existing = state.session.service.media[index]
                guard existing.mimeType == args.string("mime_type") else { throw StudioError("The image file type does not match its contents.") }
                // It came from another computer and its bytes hadn't arrived yet.
                if existing.data.isEmpty, existing.path == nil {
                    state.session.service.media[index].data = data
                    state.session.service.media[index].cloudMissing = nil
                }
                return ["media_id": existing.id]
            }
            let asset = MediaAsset(id: id, name: name, mimeType: args.string("mime_type"), data: data)
            state.session.service.media.append(asset)
            return ["media_id": asset.id]
        },
        CommandDefinition("link_media", "Add a video on this Mac to this service without copying it in: it plays from where it is, at any size. Use it for long or high-quality videos. The same file links once. collect_media copies linked videos into the Screens library.", [
            CommandField("path", "string", "Full path of an MP4, M4V or MOV file."),
            CommandField("name", "string", "Name in the media library. Defaults to the file name.", required: false)
        ], result: CommandField.structure([mediaID]), draftEdit: true) { state, args in
            let asset = try MediaAsset.linked(path: args.string("path"), name: args.optionalString("name"))
            if let existing = state.session.service.media.first(where: { $0.path == asset.path || $0.id == asset.id }) { return ["media_id": existing.id] }
            state.session.service.media.append(asset)
            return ["media_id": asset.id]
        },
        CommandDefinition("relink_media", "Point a linked video at its new place after the file moved or was copied to another drive. Slides that use it keep using it.", [
            mediaID, CommandField("path", "string", "Full path of the video in its new place.")
        ], result: ack, draftEdit: true) { state, args in
            guard let index = state.session.service.media.firstIndex(where: { $0.id == args.string("media_id") }) else { throw StudioError("Choose media from list_media.") }
            guard state.session.service.media[index].isLinked else { throw StudioError("That media is kept inside the service, so it cannot move.") }
            let found = try MediaAsset.linked(path: args.string("path"), name: state.session.service.media[index].name)
            guard found.mimeType == state.session.service.media[index].mimeType || state.session.service.media[index].isMovie else { throw StudioError("Choose a video for a linked video.") }
            state.session.service.media[index].path = found.path
            state.session.service.media[index].mimeType = found.mimeType
            return ["ok": true]
        },
        CommandDefinition("set_media_cloud_sync", "Choose whether an image, video or audio track goes to the cloud storage when media sync is on, as Sync to Cloud in the right-click menus of the Media bin and a playlist's tracks does. For audio, give a track's ID from list_music as media_id. Every copy in the library changes. Turning it off keeps it on the computers that already have it and stops new uploads; delete_cloud_media also removes a copy already stored.", [
            mediaID, CommandField("sync", "boolean", "true to sync it (the default), false to keep it out of the cloud.")
        ], result: ack, draftEdit: true) { state, args in
            let id = args.string("media_id")
            let sync = args.flag("sync")
            let found = try state.session.changeMediaCopies { asset in
                guard asset["id"] as? String == id else { return false }
                asset["syncToCloud"] = sync ? nil : false
                return true
            }
            let track = state.session.showSetup.audio.tracks.firstIndex { $0.id == id }
            if let track { state.session.showSetup.audio.tracks[track].syncToCloud = sync ? nil : false }
            guard found || track != nil else { throw StudioError("Choose media from list_media or a track from list_music.") }
            return ["ok": true]
        },
        CommandDefinition("set_slide_media", "Assign a library Media cue to a draft slide. It starts when the operator takes that slide.",
                          [slideID, mediaID], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            state.session.service.items[p.item].slides[p.slide].backgroundMediaID = args.string("media_id")
            return ["ok": true]
        },
        CommandDefinition("clear_slide_media", "Remove the Media cue from this draft slide. Taking an unassigned slide leaves the output's playing Media alone.",
                          [slideID], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            state.session.service.items[p.item].slides[p.slide].backgroundMediaID = nil
            state.session.service.items[p.item].slides[p.slide].triggersTheme = false
            return ["ok": true]
        }
    ] + placementCommands + mediaRemovalCommands + mediaDeletionCommands
}

extension ServicePlan {
    /// The service ready to take to another computer: linked videos small enough to carry are put inside it, and
    /// the names of those too long to carry are listed.
    func portable() -> (service: ServicePlan, linked: [String]) {
        var copy = self
        var linked: [String] = []
        for index in copy.media.indices {
            guard let path = copy.media[index].path else { continue }
            let size = copy.media[index].byteCount
            if size > 0, size <= MediaAsset.maximumMovieBytes, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                copy.media[index].data = data
                copy.media[index].path = nil
            } else {
                linked.append(copy.media[index].name)
            }
        }
        return (copy, linked)
    }
}

extension StudioSession {
    /// Changes every copy of photos and videos wherever the library keeps one: the open and archived services, saved
    /// presentations and theme layouts. `change` gets each one as its saved JSON and returns whether it changed it.
    @discardableResult
    mutating func changeMediaCopies(_ change: (inout JSONRecord) -> Bool) throws -> Bool {
        var changed = false
        func transform<T: Codable>(_ value: T) throws -> T {
            var touched = false
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
            let result = Self.visitMedia(object) { if change(&$0) { touched = true } }
            guard touched else { return value }
            changed = true
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed))
        }
        service = try transform(service)
        if let archived = archivedServices { archivedServices = try transform(archived) }
        if let saved = savedPresentations { savedPresentations = try transform(saved) }
        if let themes = presentationThemeLibrary { presentationThemeLibrary = try transform(themes) }
        if let logo = show?.logo { show?.logo = try transform(logo) }
        return changed
    }

    /// Calls `visit` on every photo or video object (one with an ID, a MIME type and data) inside saved JSON.
    static func visitMedia(_ value: Any, _ visit: (inout JSONRecord) -> Void) -> Any {
        if var object = value as? JSONRecord {
            if object["id"] is String, object["mimeType"] is String, object["data"] is String { visit(&object) }
            return object.mapValues { visitMedia($0, visit) }
        }
        if let array = value as? [Any] { return array.map { visitMedia($0, visit) } }
        return value
    }
}
