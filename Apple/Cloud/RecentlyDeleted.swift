import Foundation

/// An image, video or audio file deleted in a cloud workspace. It waits here for 30 days on every computer, then its file is
/// deleted for good. After that only its name is remembered, so a computer that was off drops its copy too.
struct DeletedCloudMedia: Identifiable, Equatable {
    var workspaceID: String
    var mediaID: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var deletedAt: String
    var deletedBy: String
    var deleteAfter: Date?
    /// The file is gone for good.
    var purged: Bool

    var id: String { workspaceID + "/" + mediaID }

    init?(_ entry: JSONRecord) {
        guard let workspace = entry["workspace_id"] as? String, let media = entry["media_id"] as? String, let at = entry["deleted_at"] as? String else { return nil }
        workspaceID = workspace
        mediaID = media
        name = entry["name"] as? String ?? media
        mimeType = entry["mime_type"] as? String ?? ""
        byteCount = (entry["byte_count"] as? NSNumber)?.int64Value ?? 0
        deletedAt = at
        deletedBy = entry["deleted_by"] as? String ?? ""
        deleteAfter = ISO8601DateFormatter.withFractions.date(from: entry["delete_after"] as? String ?? "")
        purged = entry["purged"] as? Bool ?? false
    }

    /// Whole days until the file is deleted for good.
    var daysLeft: Int { deleteAfter.map { max(0, Int(($0.timeIntervalSinceNow / 86_400).rounded(.up))) } ?? 0 }
}

/// Deleting media the same way on every computer. Screens' shared list decides: whoever deletes one, it
/// leaves every service, presentation and layout in the workspace on every computer, and a computer that was off
/// takes it out when it reconnects instead of sending it back.
extension CloudMedia {
    private var supportsDeleting: Bool { (cloud.settings.deployedVersion ?? CloudServices.bundledVersion) >= 5 }

    /// Deleting here deletes on every computer: a cloud workspace with storage is open.
    var deletesEverywhere: Bool { workspaceID != nil && enabled == true && supportsDeleting }

    /// The open workspace's file for this file is in the cloud.
    func isStored(_ mediaID: String) -> Bool { files.contains { $0.workspaceID == workspaceID && $0.mediaID == mediaID } }

    /// What Recently Deleted shows: deleted files that can still come back.
    var recentlyDeleted: [DeletedCloudMedia] { deleted.filter { !$0.purged } }

    // MARK: Deleting

    /// Deletes an image, video or audio file from the open workspace on every computer. The library changes at once, as one undo
    /// step, and the stored file moves to Recently Deleted as soon as the cloud hears about it.
    func deleteEverywhere(_ mediaID: String) throws {
        guard let store, let workspace = workspaceID, deletesEverywhere else {
            throw StudioError("Open a cloud workspace that has storage first. Use remove_media to take it out of this service only.")
        }
        openLedger(workspace)
        let stored = files.first { $0.workspaceID == workspace && $0.mediaID == mediaID }
        let copy = store.session.libraryUses(ofMedia: mediaID)
        guard copy != nil || stored != nil else { throw StudioError("Choose media from list_media or list_cloud_media.") }
        if copy != nil { try store.perform("remove_media_everywhere", ["media_id": mediaID]) }
        // Without a file in the cloud there is nothing to keep; Undo on this computer still brings it back.
        guard let stored else { return }
        let restore = try copy.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        ledger.pending[mediaID] = .init(name: copy?.asset.name ?? stored.name, mimeType: stored.mimeType, byteCount: stored.byteCount, restore: restore)
        ledger.mine.insert(mediaID)
        saveLedger()
        files.removeAll { $0.id == stored.id }
        usedMediaIDs.remove(mediaID)
        mediaChangedElsewhere()
    }

    /// Deletes stored files from the list in Settings › Cloud. One in the open workspace goes to Recently Deleted; one
    /// left by a deleted workspace has nowhere to come back to, so it is deleted for good.
    func delete(_ targets: [CloudMediaFile]) async throws {
        let known = Set(cloud.workspaces.map(\.id))
        for file in targets {
            if file.workspaceID == workspaceID, supportsDeleting {
                try deleteEverywhere(file.mediaID)
            } else if !known.contains(file.workspaceID) || !supportsDeleting {
                _ = try await cloud.call("DELETE", "/api/w/\(file.workspaceID)/media/\(file.mediaID)")
            } else {
                throw StudioError("Open the \(cloud.workspaces.first { $0.id == file.workspaceID }?.name ?? "other") workspace to delete its media.")
            }
        }
        try await checkDeletionsNow()
    }

    /// Sends waiting deletions and reads the lists again, so the page is right as soon as a button finishes.
    private func checkDeletionsNow() async throws {
        if let workspace = workspaceID { try await settleDeletions(in: workspace) }
        try await refreshListing()
    }

    /// Delete Now: the file goes for good, for everyone.
    func deleteNow(_ item: DeletedCloudMedia) async throws {
        guard cloud.settings.owner else { throw StudioError("Only a Mac signed in to Cloudflare can delete a file for good. It leaves Recently Deleted by itself after 30 days.") }
        _ = try await cloud.call("DELETE", "/api/w/\(item.workspaceID)/deleted-media/\(item.mediaID)")
        try await refreshListing()
    }

    /// Puts a deleted media file back in the media list and on its slides, on every computer.
    func restore(_ item: DeletedCloudMedia) async throws {
        guard let store, item.workspaceID == workspaceID else {
            throw StudioError("Open the \(cloud.workspaces.first { $0.id == item.workspaceID }?.name ?? "other") workspace to restore its media.")
        }
        openLedger(item.workspaceID)
        let details = try await cloud.call("GET", "/api/w/\(item.workspaceID)/deleted-media/\(item.mediaID)") as? JSONRecord ?? [:]
        // A stored file nothing used has no slides to return to; it goes back in the open service's media.
        var fallback = DeletedMediaCopy(asset: MediaAsset(id: item.mediaID, name: item.name, mimeType: item.mimeType, data: Data()))
        if item.mimeType.hasPrefix("audio/") {
            let kind = MusicTrack.mimeTypes.first { $0.value == item.mimeType }?.key
            fallback.track = MusicTrack(id: item.mediaID, name: item.name, path: "", duration: 0, fileType: kind)
        }
        let copy = (details["restore"] as? String).flatMap { try? JSONDecoder().decode(DeletedMediaCopy.self, from: Data($0.utf8)) } ?? fallback
        // The cloud forgets the deletion first, so no computer takes the file out again when it arrives.
        _ = try await cloud.call("POST", "/api/w/\(item.workspaceID)/deleted-media/\(item.mediaID)/keep", body: [:] as JSONRecord)
        ledger.handled[item.mediaID] = nil
        ledger.mine.remove(item.mediaID)
        saveLedger()
        _ = try store.perform("put_back_media", ["copy": String(decoding: try JSONEncoder().encode(copy), as: UTF8.self)])
        try await refreshListing()
        WorkspaceSync.shared.requestSync()
        requestSync()
    }

    // MARK: Carrying out deletions from everywhere

    /// Brings this computer in line with the deletions everyone made. Workspace sync calls this before it sends any
    /// edits after reconnecting, so a computer that was off never sends a deleted file back.
    func settleDeletions(in workspace: String) async throws {
        guard supportsDeleting else { return }
        openLedger(workspace)
        guard deletionsStale || !ledger.pending.isEmpty else { return }
        let rows = try await cloud.call("GET", "/api/w/\(workspace)/deleted-media") as? [JSONRecord] ?? []
        _ = try await settleDeletions(in: workspace, rows.compactMap(DeletedCloudMedia.init))
        deletionsStale = false
    }

    /// Returns whether the library changed.
    func settleDeletions(in workspace: String, _ known: [DeletedCloudMedia]) async throws -> Bool {
        guard let store, workspaceID == workspace, supportsDeleting, !known.isEmpty || !ledger.pending.isEmpty else { return false }
        openLedger(workspace)
        func library() throws -> Set<String> { Set(try WorkspaceRecords.mediaAssets(in: store.session).map(\.id)) }
        var here = try library()

        // Deletions made here go out first. One that was undone before the cloud heard of it is simply dropped.
        for (id, entry) in ledger.pending {
            if here.contains(id) {
                ledger.mine.remove(id)
            } else {
                var body: JSONRecord = ["name": entry.name, "mime_type": entry.mimeType, "byte_count": entry.byteCount]
                body["restore"] = entry.restore
                let result = try await cloud.call("POST", "/api/w/\(workspace)/deleted-media/\(id)", body: body) as? JSONRecord
                ledger.handled[id] = result?["deleted_at"] as? String
                listingStale = true
            }
            ledger.pending[id] = nil
            saveLedger()
        }

        here = try library()
        var takeOut: [String] = []
        for item in known where ledger.pending[item.mediaID] == nil {
            let id = item.mediaID
            guard ledger.handled[id] == item.deletedAt else {
                // A newer deletion made here was just sent, and this list was read before it.
                if let mine = ledger.handled[id], mine > item.deletedAt { continue }
                if here.contains(id) { takeOut.append(id) }
                ledger.handled[id] = item.deletedAt
                continue
            }
            guard here.contains(id) else { continue }
            // It is back in use after its deletion was carried out: undone here, or added again later. An edit another
            // computer was just finishing can also bring it back for a moment, and that isn't a wish to keep it.
            let age = ISO8601DateFormatter.withFractions.date(from: item.deletedAt).map { Date().timeIntervalSince($0) } ?? .infinity
            if ledger.mine.contains(id) || age > 120 {
                _ = try await cloud.call("POST", "/api/w/\(workspace)/deleted-media/\(id)/keep", body: [:] as JSONRecord)
                ledger.handled[id] = nil
                ledger.mine.remove(id)
                deleted.removeAll { $0.id == item.id }
                listingStale = true
            } else {
                takeOut.append(id)
            }
        }
        saveLedger()
        if !takeOut.isEmpty {
            try store.applyExternalChange { session in for id in takeOut { _ = session.takeOutMedia(id) } }
            here.subtract(takeOut)
        }
        dropCopies(of: known.filter { !here.contains($0.mediaID) })
        return !takeOut.isEmpty
    }

    /// Removes this computer's downloaded copies of deleted media. One still on a display stays until it leaves the
    /// screen, and the next sync removes it.
    private func dropCopies(of items: [DeletedCloudMedia]) {
        guard let store else { return }
        let playing = Set(store.outputs.compactMap { MediaLibraryItem.playingID(on: $0) })
        for item in items where !playing.contains(item.mediaID) { CloudMediaCache.remove(id: item.mediaID, mimeType: item.mimeType) }
    }

    // MARK: Commands

    static func registerDeleting(in store: StudioStore) {
        let media = CloudMedia.shared
        let mediaID = CommandField("media_id", "string", "A media_id from list_deleted_media.")
        let row = CommandField.structure([
            CommandField("media_id", "string", "The media's ID."), CommandField("workspace_id", "string", "The workspace it was deleted from."),
            CommandField("name", "string", "Its name."), CommandField("byte_count", "integer", "Its size in bytes."),
            CommandField("deleted_at", "string", "When it was deleted."), CommandField("deleted_by", "string", "The computer that deleted it."),
            CommandField("days_left", "integer", "Days until it is deleted for good."),
            CommandField("can_restore", "boolean", "Its workspace is open here, so restore_deleted_media can bring it back."),
        ])
        func find(_ args: JSONRecord) throws -> DeletedCloudMedia {
            let id = args["media_id"] as? String ?? ""
            let workspace = args["workspace_id"] as? String ?? media.workspaceID
            guard let item = media.recentlyDeleted.first(where: { $0.mediaID == id && (workspace == nil || $0.workspaceID == workspace) }) else {
                throw StudioError("That file isn't in Recently Deleted. Choose one from list_deleted_media.")
            }
            return item
        }
        let workspaceID = CommandField("workspace_id", "string", "Its workspace_id. Defaults to the open workspace.", required: false)

        store.registerNativeTool(name: "delete_media", description: "Delete an image, video or audio file from the open cloud workspace on every computer, as Delete from All Computers… in the Media bin does after its question: it leaves every service, saved presentation and theme layout, and its file waits in Recently Deleted for 30 days (list_deleted_media, restore_deleted_media). Displays showing it keep it until they change, and a file in a Mac folder is never touched. Works offline; the cloud hears about it when the connection returns. Ask first and say where it is used (get_media_library_uses). remove_media takes it out of the open service only.",
                                 inputs: CommandField.structure([PresentationCommands.mediaID])) { args in
            try media.deleteEverywhere(args["media_id"] as? String ?? "")
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "list_deleted_media", description: "List Recently Deleted, as Settings › Cloud shows it: media deleted from the cloud's workspaces in the last 30 days, the same on every computer.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("media", "array", "Deleted media, newest first.", items: row)]), readOnly: true) { _ in
            if media.cloud.isJoined { try await media.refreshListing() }
            return ["media": media.recentlyDeleted.map { ["media_id": $0.mediaID, "workspace_id": $0.workspaceID, "name": $0.name, "byte_count": $0.byteCount,
                                                          "deleted_at": $0.deletedAt, "deleted_by": $0.deletedBy, "days_left": $0.daysLeft,
                                                          "can_restore": $0.workspaceID == media.workspaceID] as JSONRecord }]
        }
        store.registerNativeAsyncTool(name: "restore_deleted_media", description: "Bring an image, video or audio file back from Recently Deleted, as Restore does: it returns to the media list and to the slides and layouts it was on, on every computer. Slides deleted or given other media since then are left alone.",
                                      inputs: CommandField.structure([mediaID])) { args in
            try await media.restore(try find(args))
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "delete_media_now", description: "Delete an image, video or audio file in Recently Deleted for good, for everyone, to free its space now, as Delete Now… does after its question. This can't be undone. Needs a Mac signed in to Cloudflare; ask first.",
                                      inputs: CommandField.structure([mediaID, workspaceID])) { args in
            try await media.deleteNow(try find(args))
            return media.statusRecord
        }
    }
}
