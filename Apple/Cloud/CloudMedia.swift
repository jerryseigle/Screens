import Foundation
#if os(macOS)
import AppKit
#endif

/// Whether the church's Cloudflare account can hold media. R2 is Cloudflare's storage; Cloudflare asks
/// for a payment method before turning it on, even though the first 10 GB each month are free.
enum CloudMediaStorage: String {
    /// Not checked, or this computer isn't signed in to Cloudflare.
    case unknown
    /// R2 is off and a card is on file with Cloudflare, so Activate Storage can turn it on.
    case needsR2 = "needs_r2"
    /// R2 is off and Cloudflare needs a card on file first, or Screens can't tell. Activate Storage opens
    /// Cloudflare's page; Screens watches and finishes by itself.
    case needsCard = "needs_card"
    /// The Cloudflare sign-in doesn't include the R2 permission. Signing in again asks for it.
    case needsPermission = "needs_permission"
    /// R2 is on and Screens can make its bucket.
    case ready
}

/// Where a cloud setup keeps its media, chosen once by an owner for everyone in it.
enum CloudStorageKind: String, CaseIterable, Identifiable {
    case googleDrive = "google_drive", cloudflare

    var id: String { rawValue }
    var title: String { self == .googleDrive ? "Google Drive" : "Cloudflare" }
}

/// The setup's storage as the cloud services report it.
struct CloudStoragePlace: Equatable {
    /// Nil until an owner chooses.
    var kind: CloudStorageKind?
    /// A new setup chooses storage before it can sync. Setups from before that rule keep syncing without.
    var required = false
    /// The storage everything is being copied to, while an owner switches.
    var movingTo: CloudStorageKind?
    var googleConnected = false
    /// The Google account, shown to everyone in the setup so they know where the files are.
    var googleAccount: String?
    /// Google stopped accepting the sign-in, so an owner has to sign in again.
    var googleSignedOut = false
    var cloudflareConnected = false
    /// Written on each file in Drive, so two setups that use one Google account never mix their files.
    var setupID = ""

    init(kind: CloudStorageKind?) {
        self.kind = kind
        cloudflareConnected = kind == .cloudflare
    }

    init(_ record: JSONRecord) {
        kind = (record["kind"] as? String).flatMap(CloudStorageKind.init)
        required = record["required"] as? Bool ?? false
        movingTo = (record["moving_to"] as? String).flatMap(CloudStorageKind.init)
        googleConnected = record["google_connected"] as? Bool ?? false
        googleAccount = record["google_account"] as? String
        googleSignedOut = record["google_problem"] is String
        cloudflareConnected = record["cloudflare_connected"] as? Bool ?? false
        setupID = record["setup_id"] as? String ?? ""
    }
}

/// One media file kept in the setup's cloud storage.
struct CloudMediaFile: Identifiable, Equatable {
    var workspaceID: String
    var mediaID: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var uploadedAt: String?
    var uploadedBy: String?
    /// The file in Google Drive, when that is where it is kept.
    var driveID: String?

    var id: String { workspaceID + "/" + mediaID }

    init?(_ entry: JSONRecord) {
        guard let workspace = entry["workspace_id"] as? String, let media = entry["media_id"] as? String else { return nil }
        workspaceID = workspace
        mediaID = media
        name = entry["name"] as? String ?? media
        mimeType = entry["mime_type"] as? String ?? ""
        byteCount = (entry["byte_count"] as? NSNumber)?.int64Value ?? 0
        uploadedAt = entry["uploaded_at"] as? String
        uploadedBy = entry["uploaded_by"] as? String
        driveID = entry["drive_id"] as? String
    }
}

/// Copies of media media sync downloaded from the cloud. A downloaded image is also put into the
/// library; a video kept on another computer's drive plays from here.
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

    /// The downloaded bytes of an image, video or audio file small enough to keep inside the library, as the computer that added
    /// it did.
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

extension MediaAsset {
    /// This computer has the file's bytes: inside the library, or at its place on this Mac.
    var hasOwnBytes: Bool { !data.isEmpty || (path.map { FileManager.default.fileExists(atPath: $0) } ?? false) }
    /// This computer can show it: its own bytes, or the copy media sync downloaded.
    var isHere: Bool { hasOwnBytes || cloudCopy != nil }
}

/// Media sync: keeps each cloud workspace's media in the storage its owner chose, Google Drive or
/// Cloudflare, so every computer has them. A computer uploads what it has that the cloud doesn't, and downloads what
/// other computers added. Screens' own list decides what belongs: a file that goes missing from the storage is sent
/// again, and an image, video or audio file deleted in Screens leaves every computer and waits in Recently Deleted.
///
/// Moving the bytes is in CloudMediaTransfer.swift, switching storage in CloudStorage.swift and deleting in
/// RecentlyDeleted.swift.
@MainActor
final class CloudMedia: ObservableObject {
    static let shared = CloudMedia()
    /// Cloudflare's free R2 storage each month, in its own units (1 GB = 1,000,000,000 bytes).
    static let freeBytes: Int64 = 10_000_000_000
    /// What R2 costs past the free amount, per GB a month, as Cloudflare lists it.
    static let pricePerGB = 0.015

    /// A file going up or down right now.
    struct Transfer: Equatable {
        var mediaID: String
        var name: String
        var upload: Bool
        var sent: Int64
        var total: Int64
    }

    /// Whether the cloud services have media storage connected. Nil until checked.
    @Published var enabled: Bool?
    /// Where media is kept. Nil until checked.
    @Published var place: CloudStoragePlace?
    /// Why the storage can't be used right now, such as Google needing an owner to sign in again. Nothing is taken for
    /// missing while this is set.
    @Published var unavailable: String?
    /// The space used and the limit. In Google Drive both count the account's mail, Google Photos and other files too, and
    /// the limit is nil for an account without one.
    @Published var quotaUsed: Int64 = 0
    @Published var quotaLimit: Int64?
    /// The storage answered that it is full.
    @Published var storageFull = false
    /// How far Cloudflare's own storage is from being ready to turn on.
    @Published var storage: CloudMediaStorage = .unknown
    /// Whether the account has a card or PayPal on file with Cloudflare. Nil until a sign-in with billing reads it.
    @Published var cardOnFile: Bool?
    /// What Screens is watching for after Activate Storage: a card on the billing page, or R2 turned on from
    /// Cloudflare's R2 page when Cloudflare won't let Screens read billing. Screens finishes by itself when it comes.
    enum Waiting: String { case card, r2 }
    @Published var waitingFor: Waiting?
    private var watch: Task<Void, Never>?
    @Published var files: [CloudMediaFile] = []
    @Published var totalBytes: Int64 = 0
    @Published var transfer: Transfer?
    @Published var waitingUploads = 0
    @Published var waitingDownloads = 0
    /// Of the open workspace's media that sync, how many are both in the cloud and on this computer.
    @Published var readyCount = 0
    @Published var syncingCount = 0
    /// Images, videos and audio that were in the storage, are gone from it, and aren't on this computer to send again.
    @Published var missingCount = 0
    @Published var message: String?
    @Published var lastChecked: Date?
    /// Activate Storage is running.
    @Published var turningOn = false
    /// Images, videos and audio the open workspace's library uses, read when the list of stored files is read, so the page
    /// can mark unused files without reading the whole library for every row.
    @Published var usedMediaIDs: Set<String> = []
    /// What is in Recently Deleted, newest first.
    @Published var deleted: [DeletedCloudMedia] = []
    /// Switching storage: how many files are across, while this computer copies them.
    @Published var moveProgress: (done: Int, total: Int)?

    weak var store: StudioStore?
    var partBytes: Int64 = 50 * 1024 * 1024
    private var running = false
    private var runAgain = false
    private var retry: Task<Void, Never>?
    /// The list of stored files may have changed since it was read: another computer said so, or the workspace changed.
    var listingStale = true
    /// Deletions made elsewhere may be waiting. Checked before this computer sends any edits after it reconnects.
    var deletionsStale = true
    /// What this computer remembers about the open workspace's media between launches.
    var ledger = CloudMediaLedger()
    var ledgerWorkspace: String?
    var drivePass: (token: String, expires: Date)?
    var moveTask: Task<Void, Never>?
    /// An owner chose Cloudflare while files are in Google Drive, so turning R2 on leads to switching.
    var wantsCloudflare = false
    var cloud: ScreensCloud { ScreensCloud.shared }

    func start(store: StudioStore) {
        self.store = store
    }

    // MARK: State

    /// The workspace whose media is being synced: the open one.
    var workspaceID: String? { cloud.isJoined ? cloud.settings.workspaceID : nil }

    /// Where one media file stands, as the media bin's badge and get_media_browser show it.
    func state(of asset: MediaAsset) -> String {
        guard let workspace = workspaceID, enabled == true else { return "off" }
        if !asset.syncsToCloud { return "not_synced" }
        if transfer?.mediaID == asset.id { return transfer?.upload == true ? "uploading" : "downloading" }
        if files.contains(where: { $0.workspaceID == workspace && $0.mediaID == asset.id }) {
            return asset.isHere ? "synced" : "waiting_to_download"
        }
        return asset.isHere ? "waiting_to_upload" : "on_another_computer"
    }

    /// Files in the open workspace's storage that nothing in its library uses any more, and files left by workspaces
    /// that were deleted.
    func unusedFiles() -> [CloudMediaFile] {
        let known = Set(cloud.workspaces.map(\.id))
        return files.filter { file in
            if !known.isEmpty, !known.contains(file.workspaceID) { return true }
            return file.workspaceID == workspaceID && !usedMediaIDs.contains(file.mediaID)
        }
    }

    func isUsed(_ file: CloudMediaFile) -> Bool? {
        if !cloud.workspaces.isEmpty, !cloud.workspaces.contains(where: { $0.id == file.workspaceID }) { return false }
        guard file.workspaceID == workspaceID else { return nil }
        return usedMediaIDs.contains(file.mediaID)
    }

    var dashboardURL: URL? {
        guard let account = cloud.settings.accountID else { return URL(string: "https://dash.cloudflare.com/?to=/:account/r2/overview") }
        return URL(string: "https://dash.cloudflare.com/\(account)/r2/overview")
    }

    /// The account's own billing page, where Cloudflare opens Add Payment Method when no card is on file.
    var billingURL: URL? {
        guard let account = cloud.settings.accountID else { return URL(string: "https://dash.cloudflare.com/?to=/:account/billing") }
        return URL(string: "https://dash.cloudflare.com/\(account)/billing")
    }

    /// Everything Settings › Cloud shows about media, for get_cloud_media_status and get_cloud_status.
    var statusRecord: JSONRecord {
        var record: JSONRecord = [
            "storage": storage.rawValue,
            "free_bytes": Self.freeBytes,
            "quota_used_bytes": quotaUsed,
            "storage_full": storageFull,
            "ready_count": readyCount,
            "syncing_count": syncingCount,
            "missing_count": missingCount,
            "recently_deleted_count": deleted.filter { !$0.purged }.count,
            "storage_required": cloud.settings.needsStorage == true,
            "google_available": GoogleDriveSignIn.available,
            "used_bytes": totalBytes,
            "file_count": files.count,
            "waiting_uploads": waitingUploads,
            "waiting_downloads": waitingDownloads,
            "turning_on": turningOn,
            "can_turn_on": cloud.settings.owner,
            "price_per_extra_gb_month": Self.pricePerGB,
        ]
        record["enabled"] = enabled
        record["kept_in"] = place?.kind?.rawValue
        record["google_account"] = place?.googleAccount
        record["google_signed_out"] = place?.googleSignedOut
        record["unavailable"] = unavailable
        record["quota_limit_bytes"] = quotaLimit
        record["switching_to"] = place?.movingTo?.rawValue
        if let moveProgress { record["switching_progress"] = ["done": moveProgress.done, "total": moveProgress.total] }
        if place?.kind != .googleDrive { record["estimated_monthly_cost"] = max(0, Double(totalBytes - Self.freeBytes) / 1_000_000_000 * Self.pricePerGB) }
        record["message"] = message
        record["last_checked"] = lastChecked.map { ISO8601DateFormatter().string(from: $0) }
        record["cloudflare_r2_page"] = dashboardURL?.absoluteString
        record["cloudflare_billing_page"] = billingURL?.absoluteString
        record["card_on_file"] = cardOnFile
        record["waiting_for"] = waitingFor?.rawValue
        if let transfer {
            record["transfer"] = ["media_id": transfer.mediaID, "name": transfer.name, "direction": transfer.upload ? "upload" : "download",
                                  "sent_bytes": transfer.sent, "total_bytes": transfer.total]
        }
        return record
    }

    func fileRecord(_ file: CloudMediaFile) -> JSONRecord {
        var record: JSONRecord = ["workspace_id": file.workspaceID, "media_id": file.mediaID, "name": file.name,
                                  "mime_type": file.mimeType, "byte_count": file.byteCount]
        record["workspace_name"] = cloud.workspaces.first { $0.id == file.workspaceID }?.name
        record["uploaded_at"] = file.uploadedAt
        record["uploaded_by"] = file.uploadedBy
        record["used"] = isUsed(file)
        return record
    }

    // MARK: Checking

    /// Reads what the cloud holds and, on a computer signed in to Cloudflare, whether R2 is ready to turn on.
    func refresh() async throws {
        guard cloud.isJoined else { forget(); return }
        try await refreshListing()
        resumeMoveIfNeeded()
        CloudflareSetup.shared.noteIfSignInEnded()
        if place?.cloudflareConnected == true {
            storage = .ready
            stopWaiting()
        } else if !(cloud.isSignedInToCloudflare && !cloud.cloudflareSignInEnded) || place?.kind == .googleDrive {
            // Without a current Cloudflare sign-in Screens can't ask whether R2 is on, and never asks to sign in just
            // to look. Activate Storage signs in and finds out.
            storage = .needsCard
        } else {
            let checked = await CloudflareSetup.shared.checkMediaStorage()
            if checked == .needsR2 {
                // R2 is off: needs_r2 only once a card is known to be on file; otherwise needs_card.
                cardOnFile = await CloudflareSetup.shared.paymentMethodOnFile()
                storage = cardOnFile == true ? .needsR2 : .needsCard
            } else {
                storage = checked
            }
        }
    }

    /// Empties what is shown, when this computer leaves the cloud.
    func forget() {
        stopWaiting()
        moveTask?.cancel()
        moveTask = nil
        moveProgress = nil
        enabled = nil
        place = nil
        unavailable = nil
        files = []
        deleted = []
        totalBytes = 0
        quotaUsed = 0
        quotaLimit = nil
        storageFull = false
        readyCount = 0
        syncingCount = 0
        missingCount = 0
        message = nil
        drivePass = nil
        listingStale = true
        deletionsStale = true
    }

    func refreshListing() async throws {
        let result: JSONRecord
        do {
            result = try await cloud.call("GET", "/api/media") as? JSONRecord ?? [:]
        } catch where (cloud.settings.deployedVersion ?? CloudServices.bundledVersion) < 2 {
            // Cloud services from before media sync answer "Not found". Choosing storage updates them.
            enabled = false
            files = []
            totalBytes = 0
            return
        }
        let on = result["enabled"] as? Bool ?? false
        // Cloud services from before there was a choice kept media only in Cloudflare.
        let now = (result["storage"] as? JSONRecord).map(CloudStoragePlace.init) ?? CloudStoragePlace(kind: on ? .cloudflare : nil)
        if now != place {
            drivePass = nil
            place = now
        }
        let needed = now.required && now.kind == nil
        if cloud.settings.needsStorage != needed { cloud.update { $0.needsStorage = needed } }
        enabled = on
        partBytes = (result["part_bytes"] as? NSNumber)?.int64Value ?? partBytes
        deleted = (result["deleted"] as? [JSONRecord] ?? []).compactMap(DeletedCloudMedia.init)
        unavailable = result["unavailable"] as? String
        lastChecked = Date()
        // The storage isn't answering, so the list read before still stands.
        guard unavailable == nil else { return }
        listingStale = false
        totalBytes = (result["total_bytes"] as? NSNumber)?.int64Value ?? 0
        let quota = result["quota"] as? JSONRecord
        quotaUsed = (quota?["used_bytes"] as? NSNumber)?.int64Value ?? totalBytes
        quotaLimit = quota == nil ? Self.freeBytes : (quota?["limit_bytes"] as? NSNumber)?.int64Value
        files = (result["objects"] as? [JSONRecord] ?? []).compactMap { CloudMediaFile($0) }
            .sorted { ($0.workspaceID, $0.name.lowercased()) < ($1.workspaceID, $1.name.lowercased()) }
        usedMediaIDs = Set((store.flatMap { try? WorkspaceRecords.mediaAssets(in: $0.session) } ?? []).map(\.id))
    }

    /// Activate Storage: turns on media sync for the whole church, from a computer signed in to Cloudflare. When R2 is
    /// off, Cloudflare's own page opens for the church to add it with a card (Screens can't add the card or, without
    /// billing permission, turn R2 on), and Screens watches and finishes by itself. Screens never sees the card.
    func turnOn() async throws {
        guard cloud.settings.owner else {
            throw StudioError("Choose storage on a Mac signed in to Cloudflare, in Settings › Cloud.")
        }
        turningOn = true
        defer { turningOn = false }
        // A sign-in from before storage existed lacks the storage permission; signing in afresh asks for it.
        if storage == .needsPermission { try await CloudflareSetup.shared.signInWithOAuth() }
        do {
            try await CloudflareSetup.shared.turnOnMedia()
        } catch R2ActivationError.needsCard {
            // Cloudflare can tell Screens about billing: the card goes on its billing page, then Screens finishes.
            storage = .needsCard
            cardOnFile = false
            open(billingURL)
            startWatching(.card)
            return
        } catch R2ActivationError.notAllowed {
            // Cloudflare won't let Screens turn R2 on: its R2 page does it, and Screens finishes when R2 is on.
            storage = .needsCard
            open(dashboardURL)
            startWatching(.r2)
            return
        } catch {
            storage = await CloudflareSetup.shared.checkMediaStorage()
            throw error
        }
        storage = .ready
        try await storageConnected(.cloudflare)
    }

    // MARK: Adding a card

    /// Stops watching for the card, as Stop Waiting does. Activate Storage starts again.
    func stopWaiting() {
        watch?.cancel()
        watch = nil
        if waitingFor != nil { waitingFor = nil }
    }

    func open(_ url: URL?) {
        #if os(macOS)
        if let url { NSWorkspace.shared.open(url) }
        #endif
    }

    /// Checks every five seconds for half an hour, then stops; Activate Storage starts it again.
    private func startWatching(_ what: Waiting) {
        watch?.cancel()
        waitingFor = what
        message = nil
        watch = Task { [weak self] in
            for _ in 0..<360 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled, self.waitingFor == what else { return }
                let arrived: Bool
                switch what {
                case .card:
                    self.cardOnFile = await CloudflareSetup.shared.paymentMethodOnFile()
                    arrived = self.cardOnFile == true
                case .r2:
                    arrived = await CloudflareSetup.shared.checkMediaStorage() == .ready
                }
                guard arrived, !Task.isCancelled, self.waitingFor == what else { continue }
                self.waitingFor = nil
                self.watch = nil
                do { try await self.turnOn() } catch { self.message = error.localizedDescription }
                return
            }
            self?.waitingFor = nil
        }
    }

    // MARK: Syncing

    func requestSync() {
        guard workspaceID != nil, !cloud.settings.syncPaused else { return }
        Task { await sync() }
    }

    /// Another computer stored, deleted or restored something in the open workspace.
    func mediaChangedElsewhere() {
        listingStale = true
        deletionsStale = true
        // Deletions are settled by the workspace sync, which then syncs media.
        WorkspaceSync.shared.requestSync()
    }

    /// Uploads this computer's media the cloud doesn't have, then downloads the ones other computers
    /// added. One run at a time; a request during a run runs again afterwards. `now` reads the stored files again even
    /// when nothing here seems to need it.
    func sync(now: Bool = false) async {
        guard let store, let workspace = workspaceID, !cloud.settings.syncPaused else { return }
        if now { listingStale = true }
        if running { runAgain = true; return }
        running = true
        retry?.cancel()
        defer {
            running = false
            transfer = nil
            if runAgain { runAgain = false; requestSync() }
        }
        openLedger(workspace)
        do {
            var assets = try WorkspaceRecords.mediaAssets(in: store.session)
            // This runs after every edit, so the stored files are read again only when there may be something to do.
            let recent = lastChecked.map { Date().timeIntervalSince($0) < 300 } ?? false
            if listingStale || !recent || !plan(assets, in: workspace).isEmpty { try await refreshListing() }
            guard enabled == true else { waitingUploads = 0; waitingDownloads = 0; return }
            if try await settleDeletions(in: workspace, deleted.filter { $0.workspaceID == workspace }) {
                assets = try WorkspaceRecords.mediaAssets(in: store.session)
            }
            // Keeping or deleting something just now changed what the storage lists.
            if listingStale { try await refreshListing() }
            guard unavailable == nil else { message = nil; return }
            noteStored(assets, in: workspace)
            let work = plan(assets, in: workspace)
            waitingUploads = work.uploads.count
            waitingDownloads = work.downloads.count
            count(assets, in: workspace)
            var problem: Error?
            var filled = false
            storageFull = false
            for asset in work.uploads {
                guard workspaceID == workspace else { return }
                do {
                    try await upload(CloudMediaUpload(asset, workspaceID: workspace), to: place?.kind ?? .cloudflare)
                    waitingUploads -= 1
                    readyCount += 1
                } catch {
                    problem = error
                    if let transferProblem = error as? CloudTransferProblem {
                        if transferProblem == .full { storageFull = true }
                        // Nothing else will go up either, but what is already stored can still come down.
                        break
                    }
                }
            }
            for asset in work.downloads {
                guard workspaceID == workspace else { return }
                do {
                    try await download(asset, from: workspace)
                    waitingDownloads -= 1
                    readyCount += 1
                    filled = true
                } catch {
                    problem = error
                    if error is CloudTransferProblem { break }
                }
            }
            if filled { try store.applyExternalChange { try WorkspaceRecords.fillDownloadedMedia(&$0) } }
            if !work.uploads.isEmpty || filled {
                try await refreshListing()
                assets = try WorkspaceRecords.mediaAssets(in: store.session)
                noteStored(assets, in: workspace)
                count(assets, in: workspace)
            }
            message = problem?.localizedDescription
            if problem != nil { tryAgainSoon() }
        } catch {
            message = error.localizedDescription
            tryAgainSoon()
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
        var downloads: [MediaAsset]
        var isEmpty: Bool { uploads.isEmpty && downloads.isEmpty }
    }

    /// What has to go up and come down, from the stored files read last. A deleted media file never goes up.
    private func plan(_ assets: [MediaAsset], in workspace: String) -> Work {
        let stored = Set(files.filter { $0.workspaceID == workspace }.map(\.mediaID))
        let gone = Set(deleted.filter { $0.workspaceID == workspace }.map(\.mediaID))
        return Work(uploads: assets.filter { $0.syncsToCloud && !stored.contains($0.id) && !gone.contains($0.id) && $0.isHere },
                    downloads: assets.filter { !$0.isHere && stored.contains($0.id) })
    }

    /// Counts what is ready on this computer and in the cloud, for "3 of 5 files ready".
    private func count(_ assets: [MediaAsset], in workspace: String) {
        let stored = Set(files.filter { $0.workspaceID == workspace }.map(\.mediaID))
        let syncing = assets.filter(\.syncsToCloud)
        syncingCount = syncing.count
        readyCount = syncing.filter { stored.contains($0.id) && $0.isHere }.count
    }

    /// Remembers what the storage holds and notices files that were there before and are gone though nobody deleted
    /// them in Screens, such as after someone chose Delete hidden app data in Google Drive. This computer sends again
    /// the ones it has; the rest come back when a computer that has them opens Screens.
    private func noteStored(_ assets: [MediaAsset], in workspace: String) {
        let stored = Set(files.filter { $0.workspaceID == workspace }.map(\.mediaID))
        if ledger.storedIn != place?.kind?.rawValue { ledger.stored = [] }
        ledger.storedIn = place?.kind?.rawValue
        let wanted = assets.filter { $0.syncsToCloud && !stored.contains($0.id) }
        let lost = Set(wanted.filter { ledger.stored.contains($0.id) || ledger.lost.contains($0.id) }.map(\.id))
        ledger.lost = lost
        ledger.stored = stored
        missingCount = wanted.filter { lost.contains($0.id) && !$0.isHere }.count
        saveLedger()
    }

    #if os(macOS)
    /// Quit asks first while an image, video or audio file is uploading, so nobody shuts a Mac before the others have the file.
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

    /// A short line about how the open workspace's media stands, as Settings › Cloud shows it.
    var readiness: String? {
        guard enabled == true, workspaceID != nil, unavailable == nil, syncingCount > 0 else { return nil }
        return readyCount >= syncingCount ? "Everything is ready" : "\(readyCount) of \(syncingCount) files ready"
    }

    /// Finds stored files from a media_id (and workspace_id, defaulting to the open workspace).
    func files(matching mediaID: String, workspaceID requested: String?) throws -> [CloudMediaFile] {
        let workspace = requested ?? workspaceID
        let matches = files.filter { $0.mediaID == mediaID && (workspace == nil || $0.workspaceID == workspace) }
        guard !matches.isEmpty else { throw StudioError("That file isn't in the cloud. Choose one from list_cloud_media.") }
        return matches
    }

    // MARK: Commands

    static func register(in store: StudioStore) {
        let media = CloudMedia.shared
        registerStorage(in: store)
        registerDeleting(in: store)
        let none = CommandField.structure([])
        let fileSchema = CommandField.structure([
            CommandField("workspace_id", "string", "The workspace it belongs to."), CommandField("media_id", "string", "The media's ID, as list_media gives it."),
            CommandField("name", "string", "Its name."), CommandField("mime_type", "string", "Its file type."),
            CommandField("byte_count", "integer", "Its size in bytes."), CommandField("workspace_name", "string", "The workspace's name.", required: false),
            CommandField("uploaded_at", "string", "When it was stored.", required: false), CommandField("uploaded_by", "string", "The computer that stored it.", required: false),
            CommandField("used", "boolean", "Whether the open workspace still uses it. Absent for other workspaces, which only say when opened.", required: false),
        ])
        func status() -> JSONRecord { media.statusRecord }

        store.registerNativeTool(name: "get_cloud_media_status", description: "Read the Media part of Settings › Cloud: where images, videos and audio are kept (kept_in: google_drive or cloudflare, absent until chosen) and the Google account, whether storage still has to be chosen before anything syncs (storage_required), the space used and the limit (quota_used_bytes and quota_limit_bytes; in Google Drive both count the account's mail, Google Photos and other files too), how many of the open workspace's files are in the cloud and on this computer (ready_count of syncing_count), files missing from the storage (missing_count), what is uploading or downloading now, what is in Recently Deleted, switching_to and switching_progress while storage is being switched, google_signed_out when an owner has to sign in to Google again, unavailable, storage_full, and any problem. For Cloudflare it also says whether R2 is ready (storage: unknown; needs_card when R2 is off and no card is known to be on file, so turn_on_cloud_media opens Cloudflare's page, although the first 10 GB a month are free; needs_r2 when R2 is off but a card is on file; needs_permission when the sign-in lacks R2; or ready), card_on_file, waiting_for (card or r2) while Screens watches Cloudflare's page, and the estimated monthly cost past the free 10 GB.",
                                 inputs: none, readOnly: true) { _ in status() }
        store.registerNativeAsyncTool(name: "check_cloud_media", description: "Check what the cloud storage holds and whether R2 is ready to turn on, as Settings › Cloud does when it opens. Returns get_cloud_media_status.",
                                      inputs: none, readOnly: true) { _ in
            try await media.refresh()
            return status()
        }
        store.registerNativeAsyncTool(name: "turn_on_cloud_media", description: "Keep media in Cloudflare, as Activate Storage does: make the storage in the setup's own Cloudflare account and connect it to the cloud services. When they are in Google Drive now, use choose_cloud_storage, which also moves them. When Cloudflare R2 is still off, Cloudflare's R2 page opens in this Mac's browser (Total Due Now: $0.00), where the church chooses Add R2 subscription to my account and Cloudflare asks for a card; Screens then checks every five seconds for half an hour (waiting_for r2) and finishes by itself. With billing permission (an API token with Billing Write) Screens turns R2 on itself, opening the billing page first if no card is on file (waiting_for card). Screens never sees or handles the card. Needs a Mac signed in to Cloudflare. Safe to run again.",
                                      inputs: none) { _ in
            try await media.turnOn()
            return status()
        }
        store.registerNativeTool(name: "open_cloudflare_r2_page", description: "Open Cloudflare's R2 page for the chosen account in this Mac's browser, which Activate Storage opens, where the church chooses Add R2 subscription to my account. Adding a payment method stays the church's decision on Cloudflare's own page.",
                                 inputs: none, outputSchema: CommandField.structure([CommandField("url", "string", "The page opened.")])) { _ in
            guard let url = media.dashboardURL else { throw StudioError("Sign in to Cloudflare first.") }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #endif
            return ["url": url.absoluteString]
        }
        store.registerNativeTool(name: "stop_waiting_for_cloudflare_card", description: "Stop checking Cloudflare after turn_on_cloud_media opened its page, as Stop Waiting does. Running turn_on_cloud_media again starts over.",
                                 inputs: none) { _ in
            media.stopWaiting()
            return status()
        }
        store.registerNativeAsyncTool(name: "sync_media_now", description: "Upload this computer's media that the open workspace's cloud storage doesn't have, and download the ones other computers added, now, as Sync Now does. It also runs on its own after every workspace sync.",
                                      inputs: none) { _ in
            await media.sync(now: true)
            return status()
        }
        store.registerNativeAsyncTool(name: "list_cloud_media", description: "List every image, video and audio file in the cloud storage, with its workspace, size and whether the open workspace still uses it, as Files in the cloud in Settings › Cloud shows.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("files", "array", "Stored files.", items: fileSchema),
                                                                                          CommandField("used_bytes", "integer", "Space they use.")]),
                                      readOnly: true) { _ in
            try await media.refresh()
            return ["files": media.files.map(media.fileRecord), "used_bytes": media.totalBytes]
        }
        store.registerNativeAsyncTool(name: "delete_cloud_media", description: "Delete a stored media file, as Delete… beside a file in Settings › Cloud does after its confirmation. In the open workspace it is the same as delete_media: it leaves every computer, and the slides that use it, and waits in Recently Deleted for 30 days. A file left by a deleted workspace is deleted for good. A file of another workspace needs that workspace open. Asking first is the caller's job; the page asks.",
                                      inputs: CommandField.structure([CommandField("media_id", "string", "A media_id from list_cloud_media."),
                                                                      CommandField("workspace_id", "string", "Its workspace_id from list_cloud_media. Defaults to the open workspace.", required: false)])) { args in
            try await media.delete(try media.files(matching: args["media_id"] as? String ?? "", workspaceID: args["workspace_id"] as? String))
            return status()
        }
        store.registerNativeAsyncTool(name: "delete_unused_cloud_media", description: "Delete every stored media file that the open workspace no longer uses, which wait in Recently Deleted for 30 days, and for good anything left by deleted workspaces, as Delete Unused… in Settings › Cloud does after its confirmation.",
                                      inputs: none) { _ in
            try await media.refresh()
            try await media.delete(media.unusedFiles())
            return status()
        }
    }
}
