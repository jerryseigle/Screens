import Foundation

/// How a picture or video looks and plays when it is the background: fit, zoom and position, flips, color,
/// blur, and for video the in and out points, speed, sound and what happens at the end. Every display, preview,
/// NDI and SDI output and the broadcast use the same settings.
struct MediaAdjustments: Codable, Equatable {
    enum Ending: String, Codable, CaseIterable {
        /// Start again from the in point.
        case loop
        /// Stop on the last frame.
        case hold
        /// Clear the Media layer when the video ends.
        case clear
    }
    var scaling = MediaScaling.fill.rawValue
    /// 1 shows the picture at its fitted size; 2 is twice as large.
    var zoom = 1.0
    /// Moves the picture, as fractions of the screen: -0.5 to 0.5.
    var offsetX = 0.0, offsetY = 0.0
    var flipHorizontal = false, flipVertical = false
    /// -1 to 1, with 0 unchanged.
    var brightness = 0.0
    /// 0 to 2, with 1 unchanged.
    var contrast = 1.0, saturation = 1.0
    /// Softness in pixels on a 1920 × 1080 screen.
    var blur = 0.0
    var trimStart = 0.0
    var trimEnd: Double?
    var rate = 1.0
    /// How loud the video's own sound is, 0 to 1. Nil is full volume.
    var volume: Double?
    /// When the video's own sound plays. Nil means nobody has chosen, which is automatic, unless a volume was saved
    /// before this choice existed: then the sound was turned on for this video.
    var sound: VideoSoundChoice?
    var ending = Ending.loop
    /// Someone chose to loop this video. Services saved before there was a choice say loop for every video, so without
    /// this a loop is automatic.
    var loopChosen: Bool?
    /// Hide the jump at the loop point with a two-second crossfade, for footage made without a seamless loop.
    var softLoop = false

    var mediaScaling: MediaScaling { MediaScaling(rawValue: scaling) ?? .fill }
    var soundChoice: VideoSoundChoice { sound ?? (volume == nil ? .automatic : volume == 0 ? .off : .on) }
    var soundVolume: Double { volume ?? 1 }
    var endingChoice: VideoEndingChoice {
        switch ending {
        case .loop: return loopChosen == true || softLoop ? .loop : .automatic
        case .hold: return .hold
        case .clear: return .clear
        }
    }
    var changesPicture: Bool { zoom != 1 || offsetX != 0 || offsetY != 0 || flipHorizontal || flipVertical || brightness != 0 || contrast != 1 || saturation != 1 || blur != 0 }


    func validate() throws {
        guard MediaScaling(rawValue: scaling) != nil, (0.1...8).contains(zoom), (-1...1).contains(offsetX), (-1...1).contains(offsetY),
              (-1...1).contains(brightness), (0...2).contains(contrast), (0...2).contains(saturation), (0...200).contains(blur),
              (0...36_000).contains(trimStart), (0.25...4).contains(rate), (0...1).contains(volume ?? 0) else {
            throw StudioError("Check the media adjustments: zoom 0.1 to 8, position −1 to 1, brightness −1 to 1, contrast and saturation 0 to 2, blur 0 to 200, speed 0.25 to 4 and volume 0 to 1.")
        }
        if let trimEnd { guard trimEnd > trimStart else { throw StudioError("The out point must come after the in point.") } }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["scaling": scaling, "zoom": zoom, "offset_x": offsetX, "offset_y": offsetY,
                                  "flip_horizontal": flipHorizontal, "flip_vertical": flipVertical, "brightness": brightness,
                                  "contrast": contrast, "saturation": saturation, "blur": blur, "trim_start": trimStart,
                                  "rate": rate, "ending": endingChoice.rawValue, "soft_loop": softLoop]
        result["trim_end"] = trimEnd
        result["sound"] = soundChoice.rawValue
        result["volume"] = soundVolume
        return result
    }

    static let fields: [CommandField] = [
        CommandField("scaling", "string", "fill crops to cover the screen, fit shows all of it, stretch distorts it to the screen.", required: false, choices: MediaScaling.allCases.map(\.rawValue)),
        CommandField("zoom", "number", "1 is the fitted size; 2 twice as large.", required: false, min: 0.1, max: 8),
        CommandField("offset_x", "number", "Move right (positive) or left, as a fraction of the screen.", required: false, min: -1, max: 1),
        CommandField("offset_y", "number", "Move down (positive) or up.", required: false, min: -1, max: 1),
        CommandField("flip_horizontal", "boolean", "Mirror left to right.", required: false),
        CommandField("flip_vertical", "boolean", "Turn upside down.", required: false),
        CommandField("brightness", "number", "−1 to 1, 0 unchanged.", required: false, min: -1, max: 1),
        CommandField("contrast", "number", "0 to 2, 1 unchanged.", required: false, min: 0, max: 2),
        CommandField("saturation", "number", "0 (gray) to 2, 1 unchanged.", required: false, min: 0, max: 2),
        CommandField("blur", "number", "Softness in pixels.", required: false, min: 0, max: 200),
        CommandField("trim_start", "number", "Video in point in seconds.", required: false, min: 0, max: 36_000),
        CommandField("trim_end", "number", "Video out point in seconds. 0 plays to the end.", required: false, min: 0, max: 36_000),
        CommandField("rate", "number", "Speed: 0.5 is half speed.", required: false, min: 0.25, max: 4),
        CommandField("sound", "string", "The video's own sound. automatic, the default, plays it while the video is by itself, like a movie, and keeps it off behind words; on always plays it; off never does.", required: false, choices: VideoSoundChoice.allCases.map(\.rawValue)),
        CommandField("volume", "number", "How loud the video's own sound is, 0 to 1. Setting it turns on a sound that was off. A negative number turns the sound off.", required: false, min: -1, max: 1),
        CommandField("ending", "string", "At the out point. automatic, the default, stops on the last frame when the video is by itself, like a movie, and loops it behind words; loop always loops; hold always stops on the last frame; clear clears the Media layer. A soft loop always loops.", required: false, choices: VideoEndingChoice.allCases.map(\.rawValue)),
        CommandField("soft_loop", "boolean", "Hide the loop point with a two-second crossfade.", required: false)
    ]

    mutating func apply(_ args: CommandValues) {
        if let v = args.optionalString("scaling") { scaling = v }
        if let v = args.optionalNumber("zoom") { zoom = v }
        if let v = args.optionalNumber("offset_x") { offsetX = v }
        if let v = args.optionalNumber("offset_y") { offsetY = v }
        if let v = args.optionalFlag("flip_horizontal") { flipHorizontal = v }
        if let v = args.optionalFlag("flip_vertical") { flipVertical = v }
        if let v = args.optionalNumber("brightness") { brightness = v }
        if let v = args.optionalNumber("contrast") { contrast = v }
        if let v = args.optionalNumber("saturation") { saturation = v }
        if let v = args.optionalNumber("blur") { blur = v }
        if let v = args.optionalNumber("trim_start") { trimStart = v }
        if let v = args.optionalNumber("trim_end") { trimEnd = v == 0 ? nil : v }
        if let v = args.optionalNumber("rate") { rate = v }
        applySound(args)
        if let v = args.optionalString("ending").flatMap(VideoEndingChoice.init(rawValue:)) {
            ending = Ending(rawValue: v.rawValue) ?? .loop
            loopChosen = v == .loop ? true : nil
            // A soft loop is a loop, so choosing something else turns it off.
            if v != .loop { softLoop = false }
        }
        if let v = args.optionalFlag("soft_loop") { softLoop = v }
    }

    private mutating func applySound(_ args: CommandValues) {
        let chosen = args.optionalString("sound").flatMap(VideoSoundChoice.init(rawValue:)), level = args.optionalNumber("volume")
        guard chosen != nil || level != nil else { return }
        var choice = chosen ?? soundChoice, loudness = soundVolume
        if let level {
            if level >= 0 { loudness = level }
            if chosen == nil { choice = level < 0 ? .off : choice == .off ? .on : choice }
        }
        // Turning a sound on that was turned all the way down should be heard.
        if choice != .off, level == nil, loudness == 0 { loudness = 1 }
        // Earlier versions of Screens read only the volume, with none meaning silent, so each choice is saved in a way
        // they play as closely as they can.
        sound = choice == .automatic && loudness == 1 ? nil : choice
        volume = choice == .off || sound == nil ? nil : loudness
    }
}

/// A folder on this Mac whose pictures, videos and sounds the media bin shows in place, so new files appear
/// without importing. A file joins the service when it is used.
struct MediaFolder: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var path: String
    var includesSubfolders = true
    var record: JSONRecord { ["id": id, "name": name, "path": path, "includes_subfolders": includesSubfolders, "available": FileManager.default.fileExists(atPath: path)] }
}

/// A song or sound for walk-in music, the offering and after the service. The file stays where it is.
struct MusicTrack: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var artist: String?
    /// Where the file is on this Mac. Empty for a track another computer added; media sync downloads its audio.
    var path: String
    var duration: Double
    /// The file's extension, such as mp3, which travels with the track because each computer has its own path.
    var fileType: String?
    /// False keeps this track's audio out of the cloud.
    var syncToCloud: Bool?

    static let mimeTypes = ["mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav", "aif": "audio/aiff", "aiff": "audio/aiff",
                            "caf": "audio/x-caf", "flac": "audio/flac", "alac": "audio/x-alac"]
    var kind: String { path.isEmpty ? (fileType ?? "") : (path as NSString).pathExtension.lowercased() }

    /// The track's audio as media sync handles it, beside images and videos.
    var asset: MediaAsset {
        var asset = MediaAsset(id: id, name: name, mimeType: Self.mimeTypes[kind] ?? "application/octet-stream", data: Data())
        asset.path = path.isEmpty ? nil : path
        asset.syncToCloud = syncToCloud
        return asset
    }

    /// The file to play: the one on this Mac, or the copy media sync downloaded.
    var file: URL? {
        if !path.isEmpty, FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        return asset.cloudCopy
    }

    /// Why the track can't play on this computer, with what to do.
    var missingMessage: String {
        path.isEmpty ? "\(name) was added on another computer and hasn't arrived here yet. It downloads once media sync has its file."
            : "\(name) cannot be found. Use relink_music_track to point it at its file."
    }

    var record: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name, "path": path, "duration": duration, "available": file != nil, "sync_to_cloud": syncToCloud ?? true]
        result["artist"] = artist
        return result
    }
}

struct MusicPlaylist: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var trackIDs: [String] = []
    var shuffle = false
    var loop = true
    /// Seconds each track fades into the next.
    var crossfade = 4.0
    var volume = 0.8
    var record: JSONRecord { ["id": id, "name": name, "track_ids": trackIDs, "shuffle": shuffle, "loop": loop, "crossfade": crossfade, "volume": volume] }
}

/// A live picture on the Video layer: a camera or capture card, an NDI source, or another app's window.
struct LiveSourceRef: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case camera, ndi, window }
    var kind: Kind
    /// Camera unique ID, NDI source name, or window app bundle ID and title written as bundle|title.
    var id: String
    var name: String
    /// The video input in Settings › Inputs this picture came from, which decides its sound and its look.
    var inputID: String?
    /// Flipped left to right, as a camera facing the stage is often wanted.
    var mirrored: Bool?
    /// Shown whole inside the screen instead of filling it.
    var fit: Bool?
    /// What object fills and video input objects store to show this source.
    var fillID: String { kind == .camera ? id : kind.rawValue + ":" + id }

    static func parse(_ fillID: String) -> LiveSourceRef? {
        if fillID.hasPrefix("ndi:") { return LiveSourceRef(kind: .ndi, id: String(fillID.dropFirst(4)), name: String(fillID.dropFirst(4))) }
        if fillID.hasPrefix("window:") { return LiveSourceRef(kind: .window, id: String(fillID.dropFirst(7)), name: String(fillID.dropFirst(7))) }
        return nil
    }
}

extension StudioSession {
    func mediaAssetIndex(_ id: String) throws -> Int {
        guard let index = service.media.firstIndex(where: { $0.id == id }) else { throw StudioError("Media not found: \(id).") }
        return index
    }
}

extension ShowCommands {
    static let mediaLibraryCommands: [CommandDefinition] = [
        CommandDefinition("get_media_adjustments", "Read how a picture or video looks and plays as a background.", [PresentationCommands.mediaID],
                          result: CommandField.structure([CommandField("adjustments", "object", "Adjustments.")]), readOnly: true) { state, args in
            let asset = state.session.service.media[try state.session.mediaAssetIndex(args.string("media_id"))]
            return ["adjustments": (asset.adjustments ?? MediaAdjustments()).record]
        },
        CommandDefinition("set_media_adjustments", "Change how a picture or video looks and plays as a background: fit, zoom, position, flips, color, blur, and for video the in and out points, speed, sound, the ending and a soft loop. Displays showing it update at once.",
                          [PresentationCommands.mediaID, CommandField("reset", "boolean", "Return every adjustment to its default first.", required: false)] + MediaAdjustments.fields,
                          result: CommandField.structure([CommandField("adjustments", "object", "Adjustments.")]), draftEdit: true) { state, args in
            let index = try state.session.mediaAssetIndex(args.string("media_id"))
            var adjustments = args.flag("reset") ? MediaAdjustments() : (state.session.service.media[index].adjustments ?? MediaAdjustments())
            adjustments.apply(args)
            try adjustments.validate()
            let updated = adjustments == MediaAdjustments() ? nil : adjustments
            state.session.service.media[index].adjustments = updated
            // What is live follows the new settings, as the operator expects from the editor's preview.
            let id = state.session.service.media[index].id
            for output in state.session.outputs.indices {
                if state.session.outputs[output].channels?.media?.backgroundMedia?.id == id { state.session.outputs[output].channels?.media?.backgroundMedia?.adjustments = updated }
                if state.session.outputs[output].channels?.announcement?.backgroundMedia?.id == id { state.session.outputs[output].channels?.announcement?.backgroundMedia?.adjustments = updated }
                if state.session.outputs[output].live?.backgroundMedia?.id == id { state.session.outputs[output].live?.backgroundMedia?.adjustments = updated }
            }
            return ["adjustments": adjustments.record]
        },
        CommandDefinition("set_media_groups", "Replace the named groups of media in the bin. A picture or video can be in several groups.",
                          [CommandField("groups", "array", "Every group, in order.", items: ShowGroup.schema)], result: PresentationCommands.ack, draftEdit: true) { state, args in
            state.session.showSetup.mediaGroups = try groups(args.raw["groups"], "media")
            return ["ok": true]
        },
        CommandDefinition("list_media_groups", "List the named groups of media in the bin.", [],
                          result: CommandField.structure([CommandField("groups", "array", "Groups.", items: ShowGroup.schema)]), readOnly: true) { state, _ in
            ["groups": state.session.showSetup.mediaGroups.map(\.record)]
        },
        CommandDefinition("list_media_folders", "List folders on this Mac shown in the media bin, and whether each can be found.", [],
                          result: CommandField.structure([CommandField("folders", "array", "Folders.", items: ["type": "object"])]), readOnly: true) { state, _ in
            ["folders": state.session.showSetup.mediaFolders.map(\.record)]
        },
        CommandDefinition("add_media_folder", "Show a folder on this Mac in the media bin. Its pictures, videos and sounds appear without importing, and new files appear as they are added.",
                          [CommandField("path", "string", "Full path of the folder."), CommandField("name", "string", "Name in the bin. Defaults to the folder's name.", required: false),
                           CommandField("include_subfolders", "boolean", "Show files in folders inside it too. Defaults to true.", required: false)],
                          result: CommandField.structure([CommandField("folder_id", "string", "Folder.")]), draftEdit: true) { state, args in
            let path = (args.string("path") as NSString).expandingTildeInPath
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else { throw StudioError("That folder is not on this Mac.") }
            let folder = MediaFolder(name: args.string("name", default: (path as NSString).lastPathComponent), path: path, includesSubfolders: args.optionalFlag("include_subfolders") ?? true)
            state.session.showSetup.mediaFolders.append(folder)
            return ["folder_id": folder.id]
        },
        CommandDefinition("update_media_folder", "Rename a media folder, point it at the folder's new place after it moved, or change whether subfolders show.",
                          [CommandField("folder_id", "string", "Folder from list_media_folders."), CommandField("name", "string", "Name.", required: false),
                           CommandField("path", "string", "New full path.", required: false), CommandField("include_subfolders", "boolean", "Show subfolders.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.showSetup.mediaFolders.index(of: args.string("folder_id"), "Folder")
            if let name = args.optionalString("name") { state.session.showSetup.mediaFolders[index].name = name }
            if let path = args.optionalString("path") {
                let full = (path as NSString).expandingTildeInPath
                guard FileManager.default.fileExists(atPath: full) else { throw StudioError("That folder is not on this Mac.") }
                state.session.showSetup.mediaFolders[index].path = full
            }
            if let deep = args.optionalFlag("include_subfolders") { state.session.showSetup.mediaFolders[index].includesSubfolders = deep }
            return ["ok": true]
        },
        CommandDefinition("remove_media_folder", "Stop showing a folder in the media bin. Nothing on disk changes.", [CommandField("folder_id", "string", "Folder.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            state.session.showSetup.mediaFolders.remove(at: try state.session.showSetup.mediaFolders.index(of: args.string("folder_id"), "Folder"))
            return ["ok": true]
        },
        CommandDefinition("check_media", "Find media problems before a service: folders, music and linked videos that moved or were deleted, music and videos kept where a drive or cloud sync could take them away, and very large videos.",
                          [], result: CommandField.structure([CommandField("problems", "array", "Problems, each with how to fix it.", items: ["type": "object"]),
                                                              CommandField("ok", "boolean", "Nothing needs attention.")]), readOnly: true) { state, _ in
            var problems: [JSONRecord] = []
            for folder in state.session.showSetup.mediaFolders where !FileManager.default.fileExists(atPath: folder.path) {
                problems.append(["kind": "missing_folder", "id": folder.id, "name": folder.name, "path": folder.path, "fix": "update_media_folder with its new path, or remove_media_folder"])
            }
            let library = LibraryPaths.music.path
            for track in state.session.showSetup.audio.tracks {
                if track.file == nil {
                    problems.append(["kind": "missing_music", "id": track.id, "name": track.name, "path": track.path,
                                     "fix": track.path.isEmpty ? "Wait for media sync, or relink_music_track to a copy on this Mac" : "relink_music_track with its new path"])
                } else if !track.path.hasPrefix(library), ["/Downloads/", "/Desktop/", "/Volumes/", "/Library/Mobile Documents/", "/CloudStorage/"].contains(where: track.path.contains) {
                    problems.append(["kind": "temporary_place", "id": track.id, "name": track.name, "path": track.path, "fix": "collect_music to copy it into the Screens library"])
                }
            }
            for asset in state.session.service.media where asset.data.count > 48 * 1024 * 1024 {
                problems.append(["kind": "large_video", "id": asset.id, "name": asset.name, "megabytes": asset.data.count / 1_048_576,
                                 "fix": "Large videos make the service file slow to save. Trim the video or use a shorter loop."])
            }
            let videos = LibraryPaths.videos.path
            for asset in state.session.service.media {
                guard let path = asset.path else { continue }
                if !FileManager.default.fileExists(atPath: path) {
                    problems.append(["kind": "missing_video", "id": asset.id, "name": asset.name, "path": path, "fix": "relink_media with its new path"])
                } else if !path.hasPrefix(videos), ["/Downloads/", "/Desktop/", "/Volumes/", "/Library/Mobile Documents/", "/CloudStorage/"].contains(where: path.contains) {
                    problems.append(["kind": "temporary_place", "id": asset.id, "name": asset.name, "path": path, "fix": "collect_media to copy it into the Screens library"])
                }
            }
            return ["problems": problems, "ok": problems.isEmpty]
        }
    ]

    static let musicCommands: [CommandDefinition] = [
        CommandDefinition("list_music", "List the music library and the music playlists.", [],
                          result: CommandField.structure([CommandField("tracks", "array", "Tracks.", items: ["type": "object"]),
                                                          CommandField("playlists", "array", "Playlists.", items: ["type": "object"])]), readOnly: true) { state, _ in
            ["tracks": state.session.showSetup.audio.tracks.map(\.record), "playlists": state.session.showSetup.musicPlaylists.map(\.record)]
        },
        CommandDefinition("register_music_tracks", "Add tracks that add_music_files has already read. Use add_music_files with file paths instead.",
                          [CommandField("tracks", "array", "Tracks with name, path and duration.", items: CommandField.structure([
                            CommandField("id", "string", "Track ID.", required: false), CommandField("name", "string", "Title."),
                            CommandField("artist", "string", "Artist.", required: false), CommandField("path", "string", "Full path."),
                            CommandField("duration", "number", "Seconds.")])),
                           CommandField("playlist_id", "string", "Also add them to this playlist.", required: false)],
                          result: CommandField.structure([CommandField("track_ids", "array", "Tracks.", items: ["type": "string"])]), draftEdit: true) { state, args in
            var ids: [String] = []
            for record in args.raw["tracks"] as? [JSONRecord] ?? [] {
                let path = record["path"] as? String ?? ""
                if let existing = state.session.showSetup.audio.tracks.first(where: { $0.path == path }) { ids.append(existing.id); continue }
                let track = MusicTrack(id: record["id"] as? String ?? UUID().uuidString, name: record["name"] as? String ?? "Track", artist: record["artist"] as? String,
                                       path: path, duration: (record["duration"] as? NSNumber)?.doubleValue ?? 0)
                state.session.showSetup.audio.tracks.append(track)
                ids.append(track.id)
            }
            if let playlist = args.optionalString("playlist_id") {
                let index = try state.session.showSetup.musicPlaylists.index(of: playlist, "Playlist")
                state.session.showSetup.musicPlaylists[index].trackIDs += ids.filter { !state.session.showSetup.musicPlaylists[index].trackIDs.contains($0) }
            }
            return ["track_ids": ids]
        },
        CommandDefinition("remove_music_tracks", "Take tracks out of the music library and every playlist. The files stay on disk.",
                          [CommandField("track_ids", "array", "Tracks.", items: ["type": "string"])], result: PresentationCommands.ack, draftEdit: true) { state, args in
            let ids = Set(args.strings("track_ids") ?? [])
            state.session.showSetup.audio.tracks.removeAll { ids.contains($0.id) }
            for index in state.session.showSetup.musicPlaylists.indices { state.session.showSetup.musicPlaylists[index].trackIDs.removeAll(where: ids.contains) }
            return ["ok": true]
        },
        CommandDefinition("relink_music_track", "Point a track at its file's new place after it moved.",
                          [CommandField("track_id", "string", "Track."), CommandField("path", "string", "New full path.")], result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.showSetup.audio.tracks.index(of: args.string("track_id"), "Track")
            let path = (args.string("path") as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else { throw StudioError("That file is not on this Mac.") }
            state.session.showSetup.audio.tracks[index].path = path
            state.session.showSetup.audio.tracks[index].fileType = (path as NSString).pathExtension.lowercased()
            return ["ok": true]
        },
        CommandDefinition("create_music_playlist", "Make a music playlist, such as Walk-in or Offering.",
                          [CommandField("name", "string", "Playlist name."), CommandField("track_ids", "array", "Tracks in order.", required: false, items: ["type": "string"]),
                           CommandField("shuffle", "boolean", "Play in a random order.", required: false), CommandField("loop", "boolean", "Start over after the last track.", required: false),
                           CommandField("crossfade", "number", "Seconds each track fades into the next.", required: false, min: 0, max: 20),
                           CommandField("volume", "number", "Playlist volume, 0 to 1.", required: false, min: 0, max: 1)],
                          result: CommandField.structure([CommandField("playlist_id", "string", "Playlist.")]), draftEdit: true) { state, args in
            try StudioValidation.name(args.string("name"), "Playlist name")
            var playlist = MusicPlaylist(name: args.string("name"))
            playlist.trackIDs = args.strings("track_ids") ?? []
            if let v = args.optionalFlag("shuffle") { playlist.shuffle = v }
            if let v = args.optionalFlag("loop") { playlist.loop = v }
            if let v = args.optionalNumber("crossfade") { playlist.crossfade = v }
            if let v = args.optionalNumber("volume") { playlist.volume = v }
            state.session.showSetup.musicPlaylists.append(playlist)
            return ["playlist_id": playlist.id]
        },
        CommandDefinition("update_music_playlist", "Change a music playlist's name, tracks, order, shuffle, looping, crossfade or volume.",
                          [CommandField("playlist_id", "string", "Playlist."), CommandField("name", "string", "Name.", required: false),
                           CommandField("track_ids", "array", "Every track, in order.", required: false, items: ["type": "string"]),
                           CommandField("shuffle", "boolean", "Random order.", required: false), CommandField("loop", "boolean", "Start over after the last track.", required: false),
                           CommandField("crossfade", "number", "Crossfade seconds.", required: false, min: 0, max: 20), CommandField("volume", "number", "Volume 0 to 1.", required: false, min: 0, max: 1)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.showSetup.musicPlaylists.index(of: args.string("playlist_id"), "Playlist")
            var playlist = state.session.showSetup.musicPlaylists[index]
            if let v = args.optionalString("name") { playlist.name = v }
            if let v = args.strings("track_ids") {
                let known = Set(state.session.showSetup.audio.tracks.map(\.id))
                guard v.allSatisfy(known.contains) else { throw StudioError("Add the tracks to the music library first.") }
                playlist.trackIDs = v
            }
            if let v = args.optionalFlag("shuffle") { playlist.shuffle = v }
            if let v = args.optionalFlag("loop") { playlist.loop = v }
            if let v = args.optionalNumber("crossfade") { playlist.crossfade = v }
            if let v = args.optionalNumber("volume") { playlist.volume = v }
            state.session.showSetup.musicPlaylists[index] = playlist
            return ["ok": true]
        },
        CommandDefinition("delete_music_playlist", "Delete a music playlist. Its tracks stay in the music library.", [CommandField("playlist_id", "string", "Playlist.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            state.session.showSetup.musicPlaylists.remove(at: try state.session.showSetup.musicPlaylists.index(of: args.string("playlist_id"), "Playlist"))
            return ["ok": true]
        },
        CommandDefinition("play_live_background", "Put a live picture on the Video layer of one display or every following display: a camera or capture card, an NDI source, or another app's window. list_live_sources lists them. To show a video input set up in Settings › Inputs, with its name, look and sound, use show_video_input.",
                          [CommandField("source_id", "string", "Source ID from list_live_sources."), CommandField("name", "string", "Name to show for it.", required: false),
                           ShowCommands.anyOutput],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let fill = args.string("source_id")
            let source = LiveSourceRef.parse(fill) ?? LiveSourceRef(kind: .camera, id: fill, name: args.string("name", default: "Camera"))
            var named = source
            if let name = args.optionalString("name") { named.name = name }
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            for index in indices { state.session.outputs[index].playVideo(LiveCue.video(named)) }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        }
    ]
}

/// Looks up a sound device's name. The Mac app sets it from Core Audio.
enum AudioDeviceNames {
    nonisolated(unsafe) static var resolve: (String) -> String? = { _ in nil }
}

/// Folders Screens keeps its own files in.
enum LibraryPaths {
    static let folderKey = "studio.library.path"
    static var root: URL {
        if let custom = UserDefaults.standard.string(forKey: folderKey), !custom.isEmpty { return URL(fileURLWithPath: custom) }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Screens")
    }
    static var music: URL { root.appendingPathComponent("Music") }
    /// Linked videos collected into the library, and large videos dragged in from other apps.
    static var videos: URL { root.appendingPathComponent("Videos") }
    /// Images and videos moved here from another app, in folders the Media bin shows.
    static var media: URL { root.appendingPathComponent("Media") }
    static var backups: URL { root.appendingPathComponent("Backups") }
    static var graphics: URL { root.appendingPathComponent("Graphics") }
    static var cache: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Screens") }
}
