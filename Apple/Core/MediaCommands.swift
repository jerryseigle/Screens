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
        FileManager.default.temporaryDirectory.appendingPathComponent("screens-movie-" + id)
            .appendingPathExtension(mimeType == "video/quicktime" ? "mov" : "mp4")
    }

    func prepareMovie() throws {
        let url = movieURL
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
    }

    var id: String
    var name: String
    var mimeType: String
    var data: Data
    var transition: TransitionSpec?

    static func identifier(for data: Data) -> String {
        "photo-" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var summary: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name, "mimeType": mimeType, "byte_count": data.count]
        result["transition"] = transition?.record
        return result
    }

    func validateImage() throws {
        guard !data.isEmpty, data.count <= (isMovie ? Self.maximumMovieBytes : Self.maximumBytes) else {
            throw StudioError("Choose an image up to 12 MiB or a movie up to 64 MiB.")
        }
        guard id == Self.identifier(for: data) else {
            throw StudioError("The photo data does not match its stored identifier. Import the original photo again.")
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
            throw StudioError("Choose a valid single JPEG or PNG photo up to 64 megapixels.")
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 8]
        guard CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw StudioError("The image data is incomplete.")
        }
    }
}

extension PresentationCommands {
    static let mediaID = CommandField("media_id", "string", "Stable photo or video ID from list_media or import_media.")
    static let assetIdentity = [
        CommandField("id", "string", "Photo ID: photo- followed by the lowercase SHA-256 digest of the original file bytes."),
        CommandField("name", "string", "Name in the media library."),
        CommandField("mimeType", "string", "Photo or video file type.", choices: MediaAsset.supportedMIMEs),
        CommandField("transition", schema: transitionSpecSchema, required: false)
    ]
    static let assetSummary = CommandField.structure(assetIdentity + [CommandField("byte_count", "integer", "Encoded file size.")])
    static let assetDocument = CommandField.structure(assetIdentity + [CommandField("data", "string", "Base64 encoded file bytes.")])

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
            try StudioValidation.name(name, "Photo name")
            let encoded = args.string("data")
            guard let data = MediaAsset.decode(encoded, mime: args.string("mime_type")) else {
                throw StudioError("Provide a valid image up to 12 MiB or movie up to 64 MiB.")
            }
            if let existing = state.session.service.media.first(where: { $0.data == data }) {
                guard existing.mimeType == args.string("mime_type") else { throw StudioError("The photo file type does not match its contents.") }
                return ["media_id": existing.id]
            }
            let asset = MediaAsset(id: MediaAsset.identifier(for: data), name: name, mimeType: args.string("mime_type"), data: data)
            state.session.service.media.append(asset)
            return ["media_id": asset.id]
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
    ] + placementCommands + mediaRemovalCommands
}
