import Foundation
#if os(macOS)
import AppKit
#endif

/// Whether the church's Cloudflare account can hold photos and videos. R2 is Cloudflare's storage; Cloudflare asks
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

/// One photo or video kept in the church's cloud storage.
struct CloudMediaFile: Identifiable, Equatable {
    var workspaceID: String
    var mediaID: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var uploadedAt: String?
    var uploadedBy: String?

    var id: String { workspaceID + "/" + mediaID }
}

/// Copies of photos and videos that media sync downloaded from the cloud. A downloaded photo is also put into the
/// library; a video kept on another computer's drive plays from here.
enum CloudMediaCache {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ChurchSimply Screens/Cloud Media", isDirectory: true)
    }()

    static func file(id: String, mimeType: String) -> URL {
        let ext = ["image/jpeg": "jpg", "image/png": "png", "video/mp4": "mp4", "video/quicktime": "mov"][mimeType] ?? "bin"
        return folder.appendingPathComponent(id).appendingPathExtension(ext)
    }

    static func cachedFile(id: String, mimeType: String) -> URL? {
        let url = file(id: id, mimeType: mimeType)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The downloaded bytes of a photo or video small enough to keep inside the library, as the computer that added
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
    /// This computer has the photo's or video's bytes: inside the library, or at its place on this Mac.
    var hasOwnBytes: Bool { !data.isEmpty || (path.map { FileManager.default.fileExists(atPath: $0) } ?? false) }
}

/// Media sync: keeps each cloud workspace's photos and videos in the church's own R2 bucket so every computer has
/// them. A computer uploads what it has that the cloud doesn't, and downloads what other computers added. Nothing
/// is ever deleted from the cloud by itself; Settings › Cloud lists what is stored and removes it on request.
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
    @Published private(set) var enabled: Bool?
    @Published private(set) var storage: CloudMediaStorage = .unknown
    /// Whether the account has a card or PayPal on file with Cloudflare. Nil until a sign-in with billing reads it.
    @Published private(set) var cardOnFile: Bool?
    /// What Screens is watching for after Activate Storage: a card on the billing page, or R2 turned on from
    /// Cloudflare's R2 page when Cloudflare won't let Screens read billing. Screens finishes by itself when it comes.
    enum Waiting: String { case card, r2 }
    @Published private(set) var waitingFor: Waiting?
    private var watch: Task<Void, Never>?
    @Published private(set) var files: [CloudMediaFile] = []
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var transfer: Transfer?
    @Published private(set) var waitingUploads = 0
    @Published private(set) var waitingDownloads = 0
    @Published private(set) var message: String?
    @Published private(set) var lastChecked: Date?
    /// Activate Storage is running.
    @Published private(set) var turningOn = false
    /// Photos and videos the open workspace's library uses, read when the list of stored files is read, so the page
    /// can mark unused files without reading the whole library for every row.
    @Published private(set) var usedMediaIDs: Set<String> = []

    private weak var store: StudioStore?
    private var partBytes: Int64 = 50 * 1024 * 1024
    private var running = false
    private var runAgain = false
    private var cloud: ScreensCloud { ScreensCloud.shared }

    func start(store: StudioStore) {
        self.store = store
    }

    // MARK: State

    /// The workspace whose media is being synced: the open one.
    private var workspaceID: String? { cloud.isJoined ? cloud.settings.workspaceID : nil }

    /// Where one photo or video stands, as the media bin's badge and get_media_browser show it.
    func state(of asset: MediaAsset) -> String {
        guard let workspace = workspaceID, enabled == true else { return "off" }
        if !asset.syncsToCloud { return "not_synced" }
        if transfer?.mediaID == asset.id { return transfer?.upload == true ? "uploading" : "downloading" }
        if files.contains(where: { $0.workspaceID == workspace && $0.mediaID == asset.id }) {
            return asset.hasOwnBytes || asset.cloudCopy != nil ? "synced" : "waiting_to_download"
        }
        return asset.hasOwnBytes ? "waiting_to_upload" : "on_another_computer"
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
            "used_bytes": totalBytes,
            "file_count": files.count,
            "waiting_uploads": waitingUploads,
            "waiting_downloads": waitingDownloads,
            "turning_on": turningOn,
            "can_turn_on": cloud.settings.owner,
            "price_per_extra_gb_month": Self.pricePerGB,
        ]
        record["enabled"] = enabled
        record["estimated_monthly_cost"] = max(0, Double(totalBytes - Self.freeBytes) / 1_000_000_000 * Self.pricePerGB)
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
        guard cloud.isJoined else { enabled = nil; files = []; totalBytes = 0; return }
        try await refreshListing()
        CloudflareSetup.shared.noteIfSignInEnded()
        if enabled != true, !(cloud.isSignedInToCloudflare && !cloud.cloudflareSignInEnded) {
            // Without a current Cloudflare sign-in Screens can't ask whether R2 is on, and never asks to sign in just
            // to look. Activate Storage signs in and finds out.
            storage = .needsCard
        } else if enabled != true {
            let checked = await CloudflareSetup.shared.checkMediaStorage()
            if checked == .needsR2 {
                // R2 is off: needs_r2 only once a card is known to be on file; otherwise needs_card.
                cardOnFile = await CloudflareSetup.shared.paymentMethodOnFile()
                storage = cardOnFile == true ? .needsR2 : .needsCard
            } else {
                storage = checked
            }
        }
        else if enabled == true { storage = .ready; stopWaiting() }
    }

    private func refreshListing() async throws {
        let result: JSONRecord
        do {
            result = try await cloud.call("GET", "/api/media") as? JSONRecord ?? [:]
        } catch where (cloud.settings.deployedVersion ?? CloudServices.bundledVersion) < 2 {
            // Cloud services from before media sync answer "Not found". Activate Storage updates them.
            enabled = false
            files = []
            totalBytes = 0
            return
        }
        enabled = result["enabled"] as? Bool ?? false
        partBytes = (result["part_bytes"] as? NSNumber)?.int64Value ?? partBytes
        totalBytes = (result["total_bytes"] as? NSNumber)?.int64Value ?? 0
        files = (result["objects"] as? [JSONRecord] ?? []).compactMap { entry in
            guard let workspace = entry["workspace_id"] as? String, let media = entry["media_id"] as? String else { return nil }
            return CloudMediaFile(workspaceID: workspace, mediaID: media, name: entry["name"] as? String ?? media,
                                  mimeType: entry["mime_type"] as? String ?? "", byteCount: (entry["byte_count"] as? NSNumber)?.int64Value ?? 0,
                                  uploadedAt: entry["uploaded_at"] as? String, uploadedBy: entry["uploaded_by"] as? String)
        }.sorted { ($0.workspaceID, $0.name.lowercased()) < ($1.workspaceID, $1.name.lowercased()) }
        usedMediaIDs = Set((store.flatMap { try? WorkspaceRecords.mediaAssets(in: $0.session) } ?? []).map(\.id))
        lastChecked = Date()
    }

    /// Activate Storage: turns on media sync for the whole church, from a computer signed in to Cloudflare. When R2 is
    /// off, Cloudflare's own page opens for the church to add it with a card (Screens can't add the card or, without
    /// billing permission, turn R2 on), and Screens watches and finishes by itself. Screens never sees the card.
    func turnOn() async throws {
        guard cloud.settings.owner else {
            throw StudioError("Activate storage on the Mac that set up Screens Cloud, in Settings › Cloud.")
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
        try await refreshListing()
        requestSync()
    }

    // MARK: Adding a card

    /// Stops watching for the card, as Stop Waiting does. Activate Storage starts again.
    func stopWaiting() {
        watch?.cancel()
        watch = nil
        waitingFor = nil
    }

    private func open(_ url: URL?) {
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

    /// Uploads this computer's photos and videos the cloud doesn't have, then downloads the ones other computers
    /// added. One run at a time; a request during a run runs again afterwards.
    func sync() async {
        guard let store, let workspace = workspaceID, !cloud.settings.syncPaused else { return }
        if running { runAgain = true; return }
        running = true
        defer {
            running = false
            transfer = nil
            if runAgain { runAgain = false; requestSync() }
        }
        do {
            try await refreshListing()
            guard enabled == true else { waitingUploads = 0; waitingDownloads = 0; return }
            let assets = try WorkspaceRecords.mediaAssets(in: store.session)
            let stored = Set(files.filter { $0.workspaceID == workspace }.map(\.mediaID))
            let uploads = assets.filter { $0.syncsToCloud && !stored.contains($0.id) && $0.hasOwnBytes }
            let downloads = assets.filter { !$0.hasOwnBytes && $0.cloudCopy == nil && stored.contains($0.id) }
            waitingUploads = uploads.count
            waitingDownloads = downloads.count
            for asset in uploads {
                try await upload(asset, to: workspace)
                waitingUploads -= 1
            }
            var filled = false
            for asset in downloads {
                try await download(asset, from: workspace)
                waitingDownloads -= 1
                filled = true
            }
            if filled { try store.applyExternalChange { try WorkspaceRecords.fillDownloadedMedia(&$0) } }
            if !uploads.isEmpty || filled { try await refreshListing() }
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    private func request(_ method: String, _ path: String, headers: [String: String] = [:]) throws -> URLRequest {
        guard let address = cloud.settings.address, let url = URL(string: address + path) else {
            throw StudioError("This computer is not joined to a cloud setup.")
        }
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = method
        if let token = cloud.deviceToken { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    private func send(_ request: URLRequest, body: Data) async throws -> JSONRecord {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.upload(for: request, from: body) }
        catch { throw StudioError("Screens could not reach the cloud services. Check the internet connection; media sync tries again on its own.") }
        let value = (try? JSONSerialization.jsonObject(with: data)) as? JSONRecord ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw StudioError(value["error"] as? String ?? "The cloud services answered with an error (\(status)).") }
        return value
    }

    private func upload(_ asset: MediaAsset, to workspace: String) async throws {
        let base = "/api/w/\(workspace)/media/\(asset.id)"
        let headers = ["content-type": asset.mimeType,
                       "x-media-name": asset.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""]
        let total = Int64(asset.path != nil ? asset.byteCount : asset.data.count)
        transfer = Transfer(mediaID: asset.id, name: asset.name, upload: true, sent: 0, total: total)
        if total <= partBytes {
            let body = try asset.path.map { try Data(contentsOf: URL(fileURLWithPath: $0), options: .mappedIfSafe) } ?? asset.data
            var put = try request("PUT", base, headers: headers)
            put.setValue(String(body.count), forHTTPHeaderField: "content-length")
            _ = try await send(put, body: body)
            transfer?.sent = total
            return
        }
        // Larger files go up in parts, which Cloudflare's free plan needs for anything over 100 MB.
        let started = try await send(try request("POST", base + "/uploads", headers: headers), body: Data())
        guard let uploadID = started["upload_id"] as? String,
              let encodedID = uploadID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw StudioError("The cloud services did not start the upload.") }
        do {
            var parts: [JSONRecord] = []
            let source: FileHandle? = try asset.path.map { try FileHandle(forReadingFrom: URL(fileURLWithPath: $0)) }
            defer { try? source?.close() }
            var offset: Int64 = 0
            var number = 1
            while offset < total {
                let length = Int(min(partBytes, total - offset))
                let chunk: Data
                if let source {
                    try source.seek(toOffset: UInt64(offset))
                    chunk = source.readData(ofLength: length)
                } else {
                    chunk = asset.data.subdata(in: Int(offset)..<Int(offset) + length)
                }
                var put = try request("PUT", base + "/uploads/\(encodedID)/\(number)")
                put.setValue(String(chunk.count), forHTTPHeaderField: "content-length")
                let part = try await send(put, body: chunk)
                parts.append(["part_number": number, "etag": part["etag"] as? String ?? ""])
                offset += Int64(chunk.count)
                transfer?.sent = offset
                number += 1
            }
            let body = try JSONSerialization.data(withJSONObject: ["parts": parts])
            _ = try await send(try request("POST", base + "/uploads/\(encodedID)/complete", headers: ["content-type": "application/json"]), body: body)
        } catch {
            _ = try? await send(try request("DELETE", base + "/uploads/\(encodedID)"), body: Data())
            throw error
        }
    }

    private func download(_ asset: MediaAsset, from workspace: String) async throws {
        transfer = Transfer(mediaID: asset.id, name: asset.name, upload: false, sent: 0,
                            total: files.first { $0.workspaceID == workspace && $0.mediaID == asset.id }?.byteCount ?? 0)
        let get = try request("GET", "/api/w/\(workspace)/media/\(asset.id)")
        let temporary: URL, response: URLResponse
        do { (temporary, response) = try await URLSession.shared.download(for: get) }
        catch { throw StudioError("Screens could not download \(asset.name). Check the internet connection; media sync tries again on its own.") }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StudioError("\(asset.name) could not be downloaded from the cloud.") }
        try FileManager.default.createDirectory(at: CloudMediaCache.folder, withIntermediateDirectories: true)
        let target = CloudMediaCache.file(id: asset.id, mimeType: asset.mimeType)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
        transfer?.sent = transfer?.total ?? 0
    }

    // MARK: Removing

    /// Removes files from the church's cloud storage. A file the open workspace still uses stops syncing too, so it
    /// isn't uploaded again; the computers that have it keep their copies.
    func delete(_ targets: [CloudMediaFile]) async throws {
        guard !targets.isEmpty else { return }
        for file in targets {
            if file.workspaceID == workspaceID, isUsed(file) == true, let store {
                try store.perform("set_media_cloud_sync", ["media_id": file.mediaID, "sync": false])
            }
            _ = try await cloud.call("DELETE", "/api/w/\(file.workspaceID)/media/\(file.mediaID)")
        }
        try await refreshListing()
    }

    /// Finds stored files from a media_id (and workspace_id, defaulting to the open workspace).
    func files(matching mediaID: String, workspaceID requested: String?) throws -> [CloudMediaFile] {
        let workspace = requested ?? workspaceID
        let matches = files.filter { $0.mediaID == mediaID && (workspace == nil || $0.workspaceID == workspace) }
        guard !matches.isEmpty else { throw StudioError("That photo or video isn't in the cloud. Choose one from list_cloud_media.") }
        return matches
    }

    // MARK: Commands

    static func register(in store: StudioStore) {
        let media = CloudMedia.shared
        let none = CommandField.structure([])
        let fileSchema = CommandField.structure([
            CommandField("workspace_id", "string", "The workspace it belongs to."), CommandField("media_id", "string", "The photo's or video's ID, as list_media gives it."),
            CommandField("name", "string", "Its name."), CommandField("mime_type", "string", "Its file type."),
            CommandField("byte_count", "integer", "Its size in bytes."), CommandField("workspace_name", "string", "The workspace's name.", required: false),
            CommandField("uploaded_at", "string", "When it was stored.", required: false), CommandField("uploaded_by", "string", "The computer that stored it.", required: false),
            CommandField("used", "boolean", "Whether the open workspace still uses it. Absent for other workspaces, which only say when opened.", required: false),
        ])
        func status() -> JSONRecord { media.statusRecord }

        store.registerNativeTool(name: "get_cloud_media_status", description: "Read the Media part of Settings › Cloud: whether media sync is on (enabled), whether Cloudflare R2 is ready (storage: unknown; needs_card when R2 is off and no card is known to be on file, so turn_on_cloud_media opens Cloudflare's page, although the first 10 GB a month are free; needs_r2 when R2 is off but a card is on file, so turn_on_cloud_media turns it on; needs_permission when the sign-in lacks R2; or ready), card_on_file when a sign-in with billing could read it, waiting_for (card or r2) while Screens watches Cloudflare's page, the space used against the 10 GB free each month, the estimated monthly cost past that, what is uploading or downloading now and any problem.",
                                 inputs: none, readOnly: true) { _ in status() }
        store.registerNativeAsyncTool(name: "check_cloud_media", description: "Check what the church's cloud storage holds and whether R2 is ready to turn on, as Settings › Cloud does when it opens. Returns get_cloud_media_status.",
                                      inputs: none, readOnly: true) { _ in
            try await media.refresh()
            return status()
        }
        store.registerNativeAsyncTool(name: "turn_on_cloud_media", description: "Activate media storage for the church, as Activate Storage does: make the church's storage in its own Cloudflare account and connect it to the cloud services. When Cloudflare R2 is still off, Cloudflare's R2 page opens in this Mac's browser (Total Due Now: $0.00), where the church chooses Add R2 subscription to my account and Cloudflare asks for a card; Screens then checks every five seconds for half an hour (waiting_for r2) and finishes by itself. With billing permission (an API token with Billing Write) Screens turns R2 on itself, opening the billing page first if no card is on file (waiting_for card). Screens never sees or handles the card. Needs a Mac signed in to Cloudflare. Safe to run again.",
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
        store.registerNativeAsyncTool(name: "sync_media_now", description: "Upload this computer's photos and videos that the open workspace's cloud storage doesn't have, and download the ones other computers added, now, as Sync Media Now does. It also runs on its own after every workspace sync.",
                                      inputs: none) { _ in
            await media.sync()
            return status()
        }
        store.registerNativeAsyncTool(name: "list_cloud_media", description: "List every photo and video in the church's cloud storage, with its workspace, size and whether the open workspace still uses it, as Files in the cloud in Settings › Cloud shows.",
                                      inputs: none, outputSchema: CommandField.structure([CommandField("files", "array", "Stored files.", items: fileSchema),
                                                                                          CommandField("used_bytes", "integer", "Space they use.")]),
                                      readOnly: true) { _ in
            try await media.refresh()
            return ["files": media.files.map(media.fileRecord), "used_bytes": media.totalBytes]
        }
        store.registerNativeAsyncTool(name: "delete_cloud_media", description: "Remove a photo or video from the church's cloud storage, as Delete… beside a file in Settings › Cloud does after its confirmation. If the open workspace still uses it, it also stops syncing (set_media_cloud_sync off) so it isn't uploaded again; computers that already have it keep their copies. Asking first is the caller's job; the page asks.",
                                      inputs: CommandField.structure([CommandField("media_id", "string", "A media_id from list_cloud_media."),
                                                                      CommandField("workspace_id", "string", "Its workspace_id from list_cloud_media. Defaults to the open workspace.", required: false)])) { args in
            try await media.delete(try media.files(matching: args["media_id"] as? String ?? "", workspaceID: args["workspace_id"] as? String))
            return status()
        }
        store.registerNativeAsyncTool(name: "delete_unused_cloud_media", description: "Remove every stored photo and video that the open workspace no longer uses, and anything left by deleted workspaces, as Delete Unused… in Settings › Cloud does after its confirmation.",
                                      inputs: none) { _ in
            try await media.refresh()
            try await media.delete(media.unusedFiles())
            return status()
        }
    }
}
