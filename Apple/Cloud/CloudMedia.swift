import Foundation
#if os(macOS)
import AppKit
#endif

/// One media file kept in the cloud for the open workspace.
struct CloudMediaFile: Identifiable, Equatable {
    var id: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var uploadedAt: String
    var uploadedBy: String

    init?(_ entry: JSONRecord) {
        guard let id = entry["media_id"] as? String else { return nil }
        self.id = id
        name = entry["name"] as? String ?? id
        mimeType = entry["mime_type"] as? String ?? ""
        byteCount = (entry["byte_count"] as? NSNumber)?.int64Value ?? 0
        uploadedAt = entry["uploaded_at"] as? String ?? ""
        uploadedBy = entry["uploaded_by"] as? String ?? ""
    }
}

/// Copies of media downloaded from the cloud. A downloaded image is also put into the library; a video kept on another
/// computer's drive plays from here.
enum CloudMediaCache {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ChurchSimply Screens/Cloud Media", isDirectory: true)
    }()

    static func file(id: String, mimeType: String) -> URL {
        let ext = ["image/jpeg": "jpg", "image/png": "png", "video/mp4": "mp4", "video/quicktime": "mov",
                   "audio/mpeg": "mp3", "audio/mp4": "m4a", "audio/aac": "aac", "audio/wav": "wav", "audio/aiff": "aiff",
                   "audio/x-caf": "caf", "audio/flac": "flac", "audio/x-alac": "alac"][mimeType] ?? "bin"
        return folder.appendingPathComponent(id).appendingPathExtension(ext)
    }

    static func cachedFile(id: String, mimeType: String) -> URL? {
        let url = file(id: id, mimeType: mimeType)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The downloaded bytes of a file small enough to keep inside the library, as the computer that added it did.
    static func embeddableData(id: String, mimeType: String) -> Data? {
        guard let url = cachedFile(id: id, mimeType: mimeType),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber else { return nil }
        let limit = mimeType.hasPrefix("video/") ? MediaAsset.maximumMovieBytes : MediaAsset.maximumBytes
        guard size.intValue > 0, size.intValue <= limit else { return nil }
        return try? Data(contentsOf: url)
    }

    static func remove(id: String, mimeType: String) {
        try? FileManager.default.removeItem(at: file(id: id, mimeType: mimeType))
    }
}

/// Counts downloaded files. A picture already on screen watches this, because a file arriving changes nothing in the
/// service that would redraw it.
@MainActor
final class MediaArrivals: ObservableObject {
    static let shared = MediaArrivals()
    @Published var count = 0
}

extension MediaAsset {
    /// This computer can show it: its bytes are inside the library or at its place on this Mac, or it was downloaded.
    var isHere: Bool { !data.isEmpty || (path.map { FileManager.default.fileExists(atPath: $0) } ?? false) || cloudCopy != nil }
}

/// What this computer remembers about one workspace's media, so a deletion made while offline goes out later and one
/// made elsewhere is carried out once.
struct CloudMediaLedger: Codable {
    /// A file deleted here that the cloud hasn't heard about yet.
    struct Pending: Codable { var name: String; var mimeType: String; var byteCount: Int64; var restore: String? }

    var pending: [String: Pending] = [:]
    /// Deletions this computer has carried out, by when each was made.
    var handled: [String: String] = [:]
    /// Deletions made on this computer.
    var mine: Set<String> = []
}

/// Keeps the open cloud workspace's images, videos and audio on every computer. This one uploads what it has that the
/// cloud doesn't, and downloads what other computers added. Sending and fetching files is in CloudMediaTransfer.swift and
/// deleting in RecentlyDeleted.swift.
@MainActor
final class CloudMedia: ObservableObject {
    static let shared = CloudMedia()

    /// A file going up or down right now.
    struct Transfer: Equatable {
        var mediaID: String
        var name: String
        var upload: Bool
        var sent: Int64
        var total: Int64
    }

    @Published private(set) var files: [CloudMediaFile] = []
    /// What is in Recently Deleted, newest first, with files already gone for good.
    @Published var deleted: [DeletedCloudMedia] = []
    @Published var transfer: Transfer?
    @Published private(set) var waitingUploads = 0
    @Published private(set) var waitingDownloads = 0
    /// Of the workspace's media that syncs, how many files are both in the cloud and on this computer.
    @Published private(set) var readyCount = 0
    @Published private(set) var syncingCount = 0
    @Published private(set) var message: String?
    /// The last upload was refused because the account's storage is full.
    @Published private(set) var storageFull = false

    weak var store: StudioStore?
    var partBytes: Int64 = 50 * 1024 * 1024
    /// The list of stored files may have changed since it was read.
    var listingStale = true
    /// Deletions made elsewhere may be waiting. Checked before this computer sends any edits after it reconnects.
    var deletionsStale = true
    var ledger = CloudMediaLedger()
    var ledgerWorkspace: String?
    private var listed: (workspace: String, at: Date)?
    private var running = false
    private var runAgain = false
    private var retry: Task<Void, Never>?
    var account: CloudAccount { .shared }

    func start(store: StudioStore) { self.store = store }

    // MARK: State

    /// The workspace whose media syncs: the open one, when it is in the cloud this computer is signed in to.
    var workspaceID: String? {
        let open = Workspaces.shared.open
        return open.isCloud && open.church == account.church ? open.id : nil
    }

    /// Where one media file stands, as the media bin's badge and get_media_browser show it.
    func state(of asset: MediaAsset) -> String {
        guard workspaceID != nil else { return "off" }
        if !asset.syncsToCloud { return "not_synced" }
        if let transfer, transfer.mediaID == asset.id { return transfer.upload ? "uploading" : "downloading" }
        if isStored(asset.id) { return asset.isHere ? "synced" : "waiting_to_download" }
        return asset.isHere ? "waiting_to_upload" : "on_another_computer"
    }

    /// The open workspace's copy of this file is in the cloud.
    func isStored(_ mediaID: String) -> Bool { workspaceID != nil && files.contains { $0.id == mediaID } }

    /// A short line about how the open workspace's media stands, as Settings › Cloud shows it.
    var readiness: String? {
        guard workspaceID != nil else { return nil }
        if let transfer {
            let percent = transfer.total > 0 ? Int(Double(transfer.sent) / Double(transfer.total) * 100) : 0
            return "\(transfer.upload ? "Uploading" : "Downloading") \(transfer.name), \(percent)%"
        }
        guard syncingCount > 0 else { return nil }
        return readyCount >= syncingCount ? "All media is ready" : "\(readyCount) of \(syncingCount) media files ready"
    }

    var statusRecord: JSONRecord {
        var record: JSONRecord = [
            "syncs": workspaceID != nil, "file_count": files.count, "ready_count": readyCount, "syncing_count": syncingCount,
            "waiting_uploads": waitingUploads, "waiting_downloads": waitingDownloads, "storage_full": storageFull,
            "recently_deleted_count": recentlyDeleted.count,
        ]
        record["message"] = message
        record["summary"] = readiness
        if let transfer {
            record["transfer"] = ["media_id": transfer.mediaID, "name": transfer.name, "direction": transfer.upload ? "upload" : "download",
                                  "sent_bytes": transfer.sent, "total_bytes": transfer.total]
        }
        return record
    }

    /// Empties what is shown, when this computer signs out.
    func forget() {
        retry?.cancel()
        files = []
        deleted = []
        listed = nil
        waitingUploads = 0
        waitingDownloads = 0
        readyCount = 0
        syncingCount = 0
        message = nil
        storageFull = false
        checkAgain()
    }

    /// Another computer may have stored, deleted or restored something.
    func checkAgain() {
        listingStale = true
        deletionsStale = true
    }

    // MARK: Syncing

    /// Reads what the cloud holds for the open workspace.
    func refreshListing() async throws {
        guard let workspace = workspaceID else { files = []; deleted = []; return }
        let result = try await account.call("GET", "w/\(workspace)/media") as? JSONRecord ?? [:]
        guard workspaceID == workspace else { return }
        partBytes = (result["part_bytes"] as? NSNumber)?.int64Value ?? partBytes
        files = (result["files"] as? [JSONRecord] ?? []).compactMap(CloudMediaFile.init)
        deleted = (result["deleted"] as? [JSONRecord] ?? []).compactMap(DeletedCloudMedia.init)
        account.take(storage: result["storage"])
        listed = (workspace, Date())
        listingStale = false
    }

    func requestSync() {
        guard workspaceID != nil, !account.settings.syncPaused else { return }
        Task { await sync() }
    }

    /// Reads the library's media off the main thread, so a large library never holds up the service.
    func libraryMedia() async throws -> [MediaAsset] {
        guard let session = store?.session else { return [] }
        return try await Task.detached(priority: .utility) { try WorkspaceRecords.mediaAssets(in: session) }.value
    }

    /// Sends and fetches whatever is missing. One run at a time; a request during a run runs again afterwards.
    /// `now` reads the stored files again even when nothing here seems to need it.
    func sync(now: Bool = false) async {
        guard let store, let workspace = workspaceID, !account.settings.syncPaused else { return }
        if now { listingStale = true }
        if running { runAgain = true; return }
        running = true
        retry?.cancel()
        defer {
            running = false
            transfer = nil
            if runAgain { runAgain = false; requestSync() }
        }
        do {
            var assets = try await libraryMedia()
            // This runs after every edit, so the stored files are read again only when there may be something to do.
            let current = listed?.workspace == workspace && Date().timeIntervalSince(listed?.at ?? .distantPast) < 300
            if listingStale || !current || !plan(assets).isEmpty { try await refreshListing() }
            guard workspaceID == workspace else { return }
            let removed = try await settleDeletions(in: workspace, deleted)
            let restored = try await restoreRequested()
            if removed || restored { assets = try await libraryMedia() }
            if listingStale { try await refreshListing() }
            guard workspaceID == workspace else { return }
            let work = plan(assets)
            waitingUploads = work.uploads.count
            waitingDownloads = work.downloads.count
            count(assets)
            var problem: Error?
            storageFull = false
            for asset in work.uploads {
                guard workspaceID == workspace else { return }
                do {
                    try await upload(CloudMediaUpload(asset), in: workspace)
                    waitingUploads -= 1
                    readyCount += 1
                } catch {
                    problem = error
                    if case .storageFull = error as? CloudError { storageFull = true; continue }
                    // Without a connection nothing else will go up either.
                    if error is CloudError { break }
                }
            }
            var fetched = false
            for file in work.downloads {
                guard workspaceID == workspace else { return }
                do {
                    try await download(file, from: workspace)
                    waitingDownloads -= 1
                    readyCount += 1
                    fetched = true
                } catch {
                    problem = error
                    if error is CloudError { break }
                }
            }
            guard workspaceID == workspace else { return }
            if fetched { try store.applyExternalChange { try WorkspaceRecords.fillDownloadedMedia(&$0) } }
            if fetched || !work.uploads.isEmpty {
                try await refreshListing()
                count(try await libraryMedia())
            }
            message = problem?.localizedDescription
            if problem != nil { tryAgainSoon() }
        } catch is CancellationError {
            return
        } catch {
            message = error.localizedDescription
            if error as? CloudError != .signedOut { tryAgainSoon() }
        }
    }

    private func tryAgainSoon() {
        listingStale = true
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            self?.requestSync()
        }
    }

    private struct Work {
        var uploads: [MediaAsset]
        var downloads: [CloudMediaFile]
        var isEmpty: Bool { uploads.isEmpty && downloads.isEmpty }
    }

    /// What has to go up and come down, from the stored files read last. Deleted media never goes up.
    private func plan(_ assets: [MediaAsset]) -> Work {
        let stored = Dictionary(files.map { ($0.id, $0) }) { first, _ in first }
        let gone = Set(deleted.map(\.id))
        return Work(uploads: assets.filter { $0.syncsToCloud && stored[$0.id] == nil && !gone.contains($0.id) && $0.isHere },
                    downloads: assets.filter { !$0.isHere }.compactMap { asset in
                        // The library's own type names the downloaded copy, so it is found again.
                        stored[asset.id].map { var file = $0; file.mimeType = asset.mimeType; return file }
                    })
    }

    private func count(_ assets: [MediaAsset]) {
        let stored = Set(files.map(\.id))
        let syncing = assets.filter(\.syncsToCloud)
        syncingCount = syncing.count
        readyCount = syncing.filter { stored.contains($0.id) && $0.isHere }.count
    }

    #if os(macOS)
    /// Quit asks first while a file is uploading, so nobody shuts a Mac before the others have the file.
    func quitScreens() {
        if let transfer, transfer.upload {
            let alert = NSAlert()
            alert.messageText = "\(transfer.name) is still uploading"
            alert.informativeText = "Other computers get it once the upload finishes. If you quit now, it carries on the next time Screens opens."
            alert.addButton(withTitle: "Keep Uploading")
            alert.addButton(withTitle: "Quit Anyway")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        NSApp.terminate(nil)
    }
    #endif

    // MARK: Commands

    static func register(in store: StudioStore) {
        let media = CloudMedia.shared
        let none = CommandField.structure([])
        registerDeleting(in: store)
        store.registerNativeTool(name: "get_cloud_media_status", description: "Read how the open cloud workspace's images, videos and audio stand: how many are in the cloud and on this computer (ready_count of syncing_count), what is uploading or downloading now, how many wait, whether the account's storage is full, and any problem. syncs is false when the open workspace is only on this computer.",
                                 inputs: none, readOnly: true) { _ in media.statusRecord }
        store.registerNativeAsyncTool(name: "sync_media_now", description: "Upload this computer's media that the open cloud workspace doesn't have and download what other computers added, now, as Sync Now does. It also runs by itself after every workspace sync.",
                                      inputs: none) { _ in
            await media.sync(now: true)
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "list_cloud_media", description: "List the images, videos and audio the open cloud workspace keeps in the cloud, with each file's size, who added it and whether the library still uses it. The website's Storage page lists every workspace's.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("files", "array", "Stored files.", items: CommandField.structure([
                                        CommandField("media_id", "string", "The media's ID, as list_media gives it."), CommandField("name", "string", "Its name."),
                                        CommandField("mime_type", "string", "Its file type."), CommandField("byte_count", "integer", "Its size in bytes."),
                                        CommandField("uploaded_at", "string", "When it was stored."), CommandField("uploaded_by", "string", "The computer that stored it."),
                                        CommandField("used", "boolean", "The library uses it."),
                                      ]))]), readOnly: true) { _ in
            try await media.refreshListing()
            let used = Set(try await media.libraryMedia().map(\.id))
            return ["files": media.files.map { ["media_id": $0.id, "name": $0.name, "mime_type": $0.mimeType, "byte_count": $0.byteCount,
                                                "uploaded_at": $0.uploadedAt, "uploaded_by": $0.uploadedBy, "used": used.contains($0.id)] as JSONRecord }]
        }
    }
}
