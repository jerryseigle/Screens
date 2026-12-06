import SwiftUI

@MainActor
final class MediaBrowserState: ObservableObject {
    static let shared = MediaBrowserState()
    @Published private(set) var query = ""
    /// The Mac folder the bin is showing, or nil for the service's own media.
    @Published private(set) var folderID: String?
    /// The chosen folder's files, refreshed while the bin shows it so new files appear on their own.
    @Published private(set) var folderFiles: [URL] = []
    /// Linked videos whose files cannot be found, rechecked while the bin is open so a moved file shows at once.
    @Published private(set) var missingLinked: Set<String> = []

    func refreshLinked(in store: StudioStore) {
        let missing = Set(store.service.media.filter { $0.isLinked && !$0.isAvailable }.map(\.id))
        if missing != missingLinked { missingLinked = missing }
    }

    /// A file in a media folder, shown in the bin without importing it.
    struct FolderEntry: Identifiable, Equatable {
        let url: URL
        var id: String { "file:" + url.path }
        var name: String { url.deletingPathExtension().lastPathComponent }
        var kind: String { MediaFolders.kind(url) }
        var symbol: String { kind == "sound" ? "music.note" : kind == "video" ? "film" : "photo" }
    }

    func entries(in store: StudioStore) -> [MediaLibraryItem] {
        MediaLibraryItem.items(in: store.service).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    func folder(in store: StudioStore) -> MediaFolder? {
        guard let folderID else { return nil }
        return store.showSetup.mediaFolders.first { $0.id == folderID }
    }

    func folderEntries(in store: StudioStore) -> [FolderEntry] {
        guard folder(in: store) != nil else { return [] }
        return folderFiles.filter { query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query) }.map(FolderEntry.init)
    }

    /// Reads the chosen folder again. Only publishes when something changed, so an idle folder costs nothing.
    func refreshFolder(in store: StudioStore) {
        let files = folder(in: store).map { MediaFolders.files(in: $0) } ?? []
        if files != folderFiles { folderFiles = files }
    }

    func nextSlide(in store: StudioStore) -> StudioSlide? {
        guard let item = store.selectedItem, let selected = store.selectedSlide,
              let position = item.slides.firstIndex(where: { $0.id == selected.id }) else { return nil }
        return item.slides.dropFirst(position + 1).first
    }

    func register(in store: StudioStore, playback settings: PlaybackButtonSettings? = nil) {
        let playback = settings ?? .shared
        let search = CommandField("query", "string", "Case-insensitive part of the name. Use an empty string to show every entry.")
        let entry = CommandField.structure([
            CommandField("id", "string", "Stable browser entry identifier. Files in a Mac folder start with file:."),
            CommandField("name", "string", "Name shown in the browser."),
            CommandField("media_id", "string", "For imported files, pass this ID to show_media or place_media.", required: false),
            CommandField("path", "string", "For a file in a Mac folder, its full path for use_folder_media.", required: false),
            CommandField("kind", "string", "picture, video or sound, for files in a Mac folder.", required: false),
            CommandField("linked", "boolean", "A video that plays from its place on this Mac.", required: false),
            CommandField("available", "boolean", "For a linked video: its file can be found. false means it moved; use relink_media.", required: false),
            CommandField("can_edit_transition", "boolean", "A media transition override is available for this imported asset."),
            CommandField("cloud_state", "string", "For imported files in a cloud workspace: off (media sync off or no workspace), synced, uploading, waiting_to_upload, downloading, waiting_to_download, on_another_computer or not_synced, as the tile's cloud badge shows.", required: false),
            CommandField("sync_to_cloud", "boolean", "For imported files: Sync to Cloud in the right-click menu. Change it with set_media_cloud_sync.", required: false),
            CommandField("can_remove", "boolean", "Remove from Library is available. Use request_operator_removal with kind media and this media_id."),
            PresentationCommands.theme()
        ])
        let target = CommandField("target_output_ids", "array", "Displays that will receive media when a browser entry is played.", items: ["type": "string"])
        let output = CommandField.structure([search, target,
                                            CommandField("source_folder_id", "string", "The Mac folder the bin is showing. Absent means the service's own media.", required: false),
                                            CommandField("folders", "array", "Mac folders the bin can show, from list_media_folders.", items: ["type": "object"]),
                                            CommandField("attach_slide_id", "string", "Current destination for Attach to selected slide.", required: false),
                                            CommandField("append_item_id", "string", "Presentation targeted by Create slide from media.", required: false),
                                            CommandField("insert_before_slide_id", "string", "Destination for inserting after the selection, when a following slide exists.", required: false), CommandField("visible", "boolean", "Whether the operator has opened the media shelf."),
                                            CommandField("entries", "array", "Matching imported files and built-in themes, or the chosen folder's files. Pass the supplied media_id or theme to show_media, or any id to play_browser_media.", items: entry),
                                            CommandField("playing_id", "string", "Browser entry currently playing on the selected display.", required: false)])
        let state = { [weak store] () throws -> JSONRecord in
            guard let store else { throw StudioError("Open Screens to see the media browser.") }
            var result: JSONRecord = ["query": self.query, "target_output_ids": playback.scope.destination(in: store).outputIDs, "visible": DeskNavigation.shared.mediaOpen,
                                      "folders": store.showSetup.mediaFolders.map(\.record)]
            if self.folder(in: store) != nil {
                self.refreshFolder(in: store)
                result["source_folder_id"] = self.folderID
                result["entries"] = self.folderEntries(in: store).map { file -> JSONRecord in
                    var fields: JSONRecord = ["id": file.id, "name": file.name, "path": file.url.path, "kind": file.kind, "can_edit_transition": false, "can_remove": false]
                    fields["media_id"] = MediaFolders.existingMediaID(for: file.url, in: store)
                    return fields
                }
            } else {
                self.refreshLinked(in: store)
                result["entries"] = self.entries(in: store).map { entry in
                    var fields = entry.commandFields
                    fields["id"] = entry.id
                    fields["name"] = entry.name
                    if case .asset(let asset) = entry, asset.isLinked {
                        fields["linked"] = true
                        fields["available"] = !self.missingLinked.contains(asset.id)
                    }
                    if case .asset(let asset) = entry {
                        fields["cloud_state"] = CloudMedia.shared.state(of: asset)
                        fields["sync_to_cloud"] = asset.syncsToCloud
                    }
                    fields["can_edit_transition"] = fields["media_id"] != nil
                    fields["can_remove"] = fields["media_id"] != nil
                    return fields
                }
            }
            result["attach_slide_id"] = store.selectedSlide?.id
            result["append_item_id"] = store.selectedItem?.id
            result["insert_before_slide_id"] = self.nextSlide(in: store)?.id
            result["playing_id"] = MediaLibraryItem.playingID(on: store.selectedOutput)
            return result
        }
        store.registerNativeTool(name: "play_browser_media", description: "Play a Media shelf entry on the operator's current playback destination, exactly as clicking its thumbnail. A picture or video from a Mac folder joins the service media the first time; a sound plays in the music player. Use get_media_browser for the entry ID and affected displays.",
                                 inputs: CommandField.structure([CommandField("entry_id", "string", "ID from get_media_browser.")]),
                                 outputSchema: CommandField.structure([target])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let id = args["entry_id"] as? String ?? ""
            let item: MediaLibraryItem
            if id.hasPrefix("file:") {
                let url = URL(fileURLWithPath: String(id.dropFirst(5)))
                if MediaFolders.kind(url) == "sound" {
                    Task { @MainActor in
                        do { _ = try await store.performAsync("use_folder_media", ["path": url.path, "play": true]) }
                        catch { ServiceFiles.shared.issue = error.localizedDescription }
                    }
                    return ["target_output_ids": []]
                }
                let media = try MediaFolders.importFile(url, store: store)
                guard let asset = store.service.media.first(where: { $0.id == media }) else { throw StudioError("That file could not be added.") }
                item = .asset(asset)
            } else {
                guard let entry = MediaLibraryItem.items(in: store.service).first(where: { $0.id == id }) else { throw StudioError("Choose an entry from the Media browser.") }
                item = entry
            }
            let ids = playback.scope.destination(in: store).outputIDs
            switch playback.scope {
            case .service: try store.perform("play_service_media", item.commandFields)
            case .selectedOutput:
                guard let output = ids.first else { throw StudioError("Select a display for media playback.") }
                try store.perform("show_media", item.playbackFields(on: output))
            }
            return ["target_output_ids": ids]
        }
        store.registerNativeTool(name: "get_media_browser", description: "Read the operator's media search, which source the bin shows (the service's media or a Mac folder), the matching entries, and the playing entry.",
                                 inputs: CommandField.structure([]), outputSchema: output, readOnly: true) { _ in try state() }
        store.registerNativeTool(name: "set_media_browser_search", description: "Set or clear the Media shelf's name filter. Use show_media_browser to open the shelf.",
                                 inputs: CommandField.structure([search]), outputSchema: output) { args in
            self.query = args["query"] as? String ?? ""
            return try state()
        }
        store.registerNativeTool(name: "set_media_browser_source", description: "Choose what the Media bin shows: the service's own media, or one of the Mac folders from list_media_folders, whose files show in place without importing.",
                                 inputs: CommandField.structure([CommandField("folder_id", "string", "Folder to show. An empty string shows the service's media.")]),
                                 outputSchema: output) { [weak store] args in
            let id = args["folder_id"] as? String ?? ""
            if id.isEmpty { self.folderID = nil } else {
                guard let folder = store?.showSetup.mediaFolders.first(where: { $0.id == id }) else { throw StudioError("Choose a folder from list_media_folders.") }
                guard FileManager.default.fileExists(atPath: folder.path) else { throw StudioError("\(folder.name) cannot be found. Point it at its new place with update_media_folder.") }
                self.folderID = id
            }
            if let store { self.refreshFolder(in: store) }
            return try state()
        }
    }
}
