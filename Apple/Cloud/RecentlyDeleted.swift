import Foundation

/// An image, video or audio file deleted in the open cloud workspace. It waits for 30 days on every computer, then its file
/// is deleted for good. After that only its name is remembered, so a computer that was off drops its copy too.
struct DeletedCloudMedia: Identifiable, Equatable {
    var id: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var deletedAt: String
    var deletedBy: String
    var deleteAfter: Date?
    /// Someone pressed Restore on the website, so the next computer with the workspace open puts it back.
    var restoreRequested: Bool
    /// The file is gone for good.
    var purged: Bool

    init?(_ entry: JSONRecord) {
        guard let media = entry["media_id"] as? String, let at = entry["deleted_at"] as? String else { return nil }
        id = media
        name = entry["name"] as? String ?? media
        mimeType = entry["mime_type"] as? String ?? ""
        byteCount = (entry["byte_count"] as? NSNumber)?.int64Value ?? 0
        deletedAt = at
        deletedBy = entry["deleted_by"] as? String ?? ""
        deleteAfter = ISO8601DateFormatter.withFractions.date(from: entry["delete_after"] as? String ?? "")
        restoreRequested = entry["restore_requested"] as? Bool ?? false
        purged = entry["purged"] as? Bool ?? false
    }

    /// Whole days until the file is deleted for good.
    var daysLeft: Int { deleteAfter.map { max(0, Int(($0.timeIntervalSinceNow / 86_400).rounded(.up))) } ?? 0 }
}

/// Deleting media the same way on every computer. Whoever deletes a file, it leaves every service, presentation and
/// layout in the workspace on every computer, and a computer that was off takes it out when it reconnects instead of
/// sending it back.
extension CloudMedia {
    /// Deleting here deletes on every computer: a cloud workspace is open.
    var deletesEverywhere: Bool { workspaceID != nil }

    /// Deleted files that can still come back.
    var recentlyDeleted: [DeletedCloudMedia] { deleted.filter { !$0.purged } }

    // MARK: What this computer remembers

    func openLedger(_ workspace: String) {
        guard ledgerWorkspace != workspace else { return }
        ledger = (try? JSONDecoder().decode(CloudMediaLedger.self, from: Data(contentsOf: Workspaces.file(workspace, "media")))) ?? CloudMediaLedger()
        ledgerWorkspace = workspace
    }

    private func saveLedger() {
        guard let workspace = ledgerWorkspace else { return }
        try? FileManager.default.createDirectory(at: Workspaces.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(ledger).write(to: Workspaces.file(workspace, "media"), options: .atomic)
    }

    // MARK: Deleting

    /// Deletes a file from the open workspace on every computer. The library changes at once, as one undo step, and the
    /// stored file moves to Recently Deleted as soon as the cloud hears about it.
    func deleteEverywhere(_ mediaID: String) throws {
        guard let store, let workspace = workspaceID else {
            throw StudioError("Open a cloud workspace first. Use remove_media to take it out of this service only.")
        }
        openLedger(workspace)
        let stored = files.first { $0.id == mediaID }
        let copy = store.session.libraryUses(ofMedia: mediaID)
        guard copy != nil || stored != nil else { throw StudioError("Choose media from list_media or list_cloud_media.") }
        if copy != nil { try store.perform("remove_media_everywhere", ["media_id": mediaID]) }
        // Without a file in the cloud there is nothing to keep; Undo on this computer still brings it back.
        guard let stored else { return }
        let restore = try copy.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        ledger.pending[mediaID] = .init(name: copy?.asset.name ?? stored.name, mimeType: stored.mimeType, byteCount: stored.byteCount, restore: restore)
        ledger.mine.insert(mediaID)
        saveLedger()
        WorkspaceSync.shared.requestSync()
    }

    /// Delete Now: the file goes for good, for everyone.
    func deleteNow(_ item: DeletedCloudMedia) async throws {
        guard let workspace = workspaceID else { throw CloudError.signedOut }
        guard account.isOwner else { throw StudioError("Only an owner can delete a file for good. It leaves Recently Deleted by itself after 30 days.") }
        _ = try await account.call("DELETE", "w/\(workspace)/deleted-media/\(item.id)")
        try await refreshListing()
    }

    /// Puts deleted media back in the media list and on its slides, on every computer.
    func restore(_ item: DeletedCloudMedia) async throws {
        guard let store, let workspace = workspaceID else { throw StudioError("Open the workspace it was deleted from first.") }
        openLedger(workspace)
        // Only the computer the cloud answers with kept puts it back, so two never both do.
        let answer = try await account.call("POST", "w/\(workspace)/deleted-media/\(item.id)/keep", body: [:]) as? JSONRecord ?? [:]
        listingStale = true
        guard answer["kept"] as? Bool == true, workspaceID == workspace else { return }
        deleted.removeAll { $0.id == item.id }
        ledger.handled[item.id] = nil
        ledger.mine.remove(item.id)
        saveLedger()
        // A stored file nothing used has no slides to return to; it goes back in the open service's media.
        var fallback = DeletedMediaCopy(asset: MediaAsset(id: item.id, name: item.name, mimeType: item.mimeType, data: Data()))
        if item.mimeType.hasPrefix("audio/") {
            let kind = MusicTrack.mimeTypes.first { $0.value == item.mimeType }?.key
            fallback.track = MusicTrack(id: item.id, name: item.name, path: "", duration: 0, fileType: kind)
        }
        let copy = (answer["restore"] as? String).flatMap { try? JSONDecoder().decode(DeletedMediaCopy.self, from: Data($0.utf8)) } ?? fallback
        _ = try store.perform("put_back_media", ["copy": String(decoding: try JSONEncoder().encode(copy), as: UTF8.self)])
        WorkspaceSync.shared.requestSync()
    }

    /// Carries out Restore pressed on the website. Returns whether the library changed.
    func restoreRequested() async throws -> Bool {
        let wanted = recentlyDeleted.filter(\.restoreRequested)
        for item in wanted { try await restore(item) }
        return !wanted.isEmpty
    }

    // MARK: Carrying out deletions from everywhere

    /// Brings this computer in line with the deletions everyone made. Workspace sync calls this before it sends any
    /// edits after reconnecting, so a computer that was off never sends a deleted file back.
    func settleDeletions(in workspace: String) async throws {
        guard workspaceID == workspace else { return }
        openLedger(workspace)
        guard deletionsStale || !ledger.pending.isEmpty else { return }
        let rows = try await account.call("GET", "w/\(workspace)/deleted-media") as? [JSONRecord] ?? []
        _ = try await settleDeletions(in: workspace, rows.compactMap(DeletedCloudMedia.init))
        deletionsStale = false
    }

    /// Returns whether the library changed.
    func settleDeletions(in workspace: String, _ known: [DeletedCloudMedia]) async throws -> Bool {
        guard let store, workspaceID == workspace, !known.isEmpty || !ledger.pending.isEmpty else { return false }
        openLedger(workspace)
        /// After each wait, another workspace may have been opened. Its library must be left alone.
        func stillOpen() throws { if workspaceID != workspace || ledgerWorkspace != workspace { throw CancellationError() } }
        var here = Set(try await libraryMedia().map(\.id))
        try stillOpen()

        // Deletions made here go out first. One that was undone before the cloud heard of it is simply dropped.
        for (id, entry) in ledger.pending {
            if here.contains(id) {
                ledger.mine.remove(id)
            } else {
                var body: JSONRecord = ["name": entry.name, "mime_type": entry.mimeType, "byte_count": entry.byteCount]
                body["restore"] = entry.restore
                let result = try await account.call("POST", "w/\(workspace)/deleted-media/\(id)", body: body) as? JSONRecord
                try stillOpen()
                ledger.handled[id] = result?["deleted_at"] as? String
                listingStale = true
            }
            ledger.pending[id] = nil
            saveLedger()
        }

        here = Set(try await libraryMedia().map(\.id))
        try stillOpen()
        var takeOut: [String] = []
        for item in known where ledger.pending[item.id] == nil {
            let id = item.id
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
                _ = try await account.call("POST", "w/\(workspace)/deleted-media/\(id)/keep", body: [:])
                try stillOpen()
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
        dropCopies(of: known.filter { !here.contains($0.id) })
        return !takeOut.isEmpty
    }

    /// Removes this computer's downloaded copies of deleted media. One still on a display stays until it leaves the
    /// screen, and one another workspace on this Mac uses, stays; the next sync looks again.
    private func dropCopies(of items: [DeletedCloudMedia]) {
        guard let store else { return }
        let playing = Set(store.ownOutputs.compactMap { MediaLibraryItem.playingID(on: $0) })
        for item in items where CloudMediaCache.cachedFile(id: item.id, mimeType: item.mimeType) != nil && !playing.contains(item.id) && !Workspaces.shared.keptWorkspacesUse(item.id) {
            CloudMediaCache.remove(id: item.id, mimeType: item.mimeType)
        }
    }

    // MARK: Commands

    static func registerDeleting(in store: StudioStore) {
        let media = CloudMedia.shared
        let mediaID = CommandField("media_id", "string", "A media_id from list_deleted_media.")
        let row = CommandField.structure([
            CommandField("media_id", "string", "The media's ID."), CommandField("name", "string", "Its name."), CommandField("byte_count", "integer", "Its size in bytes."),
            CommandField("deleted_at", "string", "When it was deleted."), CommandField("deleted_by", "string", "The computer that deleted it."),
            CommandField("days_left", "integer", "Days until it is deleted for good."),
        ])
        func find(_ args: JSONRecord) throws -> DeletedCloudMedia {
            guard let item = media.recentlyDeleted.first(where: { $0.id == args["media_id"] as? String }) else {
                throw StudioError("That file isn't in Recently Deleted. Choose one from list_deleted_media.")
            }
            return item
        }
        store.registerNativeTool(name: "delete_media", description: "Delete an image, video or audio file from the open cloud workspace on every computer, as Delete from All Computers… in the Media bin does after its question: it leaves every service, saved presentation and theme layout, and its file waits in Recently Deleted for 30 days (list_deleted_media, restore_deleted_media). Displays showing it keep it until they change, and a file in a Mac folder is never touched. Works offline; the cloud hears about it when the connection returns. Ask first and say where it is used (get_media_library_uses). remove_media takes it out of the open service only.",
                                 inputs: CommandField.structure([PresentationCommands.mediaID])) { args in
            try media.deleteEverywhere(args["media_id"] as? String ?? "")
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "list_deleted_media", description: "List Recently Deleted for the open cloud workspace: media deleted on any computer in the last 30 days, as the website's Storage page shows it.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("media", "array", "Deleted media, newest first.", items: row)]), readOnly: true) { _ in
            try await media.refreshListing()
            return ["media": media.recentlyDeleted.map { ["media_id": $0.id, "name": $0.name, "byte_count": $0.byteCount, "deleted_at": $0.deletedAt,
                                                          "deleted_by": $0.deletedBy, "days_left": $0.daysLeft] as JSONRecord }]
        }
        store.registerNativeAsyncTool(name: "restore_deleted_media", description: "Bring an image, video or audio file back from Recently Deleted, as Restore on the website does: it returns to the media list and to the slides and layouts it was on, on every computer. Slides deleted or given other media since then are left alone.",
                                      inputs: CommandField.structure([mediaID])) { args in
            try await media.restore(try find(args))
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "delete_media_now", description: "Delete an image, video or audio file in Recently Deleted for good, for everyone, to free its space now, as Delete now on the website does after its question. This can't be undone. Only an owner can; ask first.",
                                      inputs: CommandField.structure([mediaID])) { args in
            try await media.deleteNow(try find(args))
            return media.statusRecord
        }
    }
}
