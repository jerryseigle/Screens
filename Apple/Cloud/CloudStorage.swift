import Foundation
#if os(macOS)
import AppKit
#endif

/// Choosing where a cloud setup keeps its media, and switching between Google Drive and Cloudflare later.
/// An owner chooses once for everyone; computers that joined with an invite never see the question.
extension CloudMedia {
    /// Remembers that this Mac is the one copying files across, so it carries on after Screens opens again.
    private static let movingKey = "screens.cloud.moving_storage"
    static let googleStoragePage = URL(string: "https://one.google.com/storage")!

    private var ownerOnly: StudioError { StudioError("Storage is chosen on a Mac signed in to Cloudflare, in Settings › Cloud.") }

    // MARK: Choosing

    /// Chooses storage, or switches to it when the setup already keeps its files in the other one.
    func choose(_ kind: CloudStorageKind) async throws {
        guard cloud.isJoined, cloud.settings.owner else { throw ownerOnly }
        switch kind {
        case .googleDrive:
            if place?.googleConnected == true, place?.googleSignedOut != true { try await storageConnected(.googleDrive) }
            else { try await connectGoogle() }
        case .cloudflare:
            wantsCloudflare = true
            if place?.cloudflareConnected == true { try await storageConnected(.cloudflare) } else { try await turnOn() }
        }
    }

    /// Signs in to Google and gives the sign-in to the setup's own cloud services, for the first time or after Google
    /// ended it. `replacing` accepts a different Google account than the one the files are in now.
    func connectGoogle(replacing: Bool = false) async throws {
        guard cloud.isJoined, cloud.settings.owner else { throw ownerOnly }
        if (cloud.settings.deployedVersion ?? 0) < 5 { try await CloudflareSetup.shared.updateServices() }
        let signIn = try await GoogleDriveSignIn.shared.signIn()
        cloud.progress = "Connecting Google Drive…"
        defer { cloud.progress = nil }
        do {
            _ = try await cloud.call("POST", "/api/storage/google", body: ["refresh_token": signIn, "client_id": GoogleDriveSignIn.clientID, "replace": replacing])
        } catch {
            // The files are in another Google account. The page asks before using this one instead.
            if !replacing, error.localizedDescription.contains("Sign in with that account") { ScreenChoices.shared.askToReplaceGoogleAccount() }
            throw error
        }
        drivePass = nil
        try await storageConnected(.googleDrive)
    }

    /// Storage was just connected. The first one is in use right away; a second one starts the switch to it.
    func storageConnected(_ kind: CloudStorageKind) async throws {
        listingStale = true
        try await refreshListing()
        if let current = place?.kind, current != kind {
            // Cloudflare can be turned on without wanting to leave Google Drive, such as by an older copy of Screens.
            guard kind == .googleDrive || wantsCloudflare else { return }
            try await startMove(to: kind)
        } else {
            wantsCloudflare = false
            try await CloudflareSetup.shared.finishMove()
            requestSync()
        }
    }

    // MARK: Switching

    /// Copies every file to the other storage, checks them all, and only then switches everyone over and empties the
    /// old one. Syncing carries on with the old storage in the meantime.
    private func startMove(to kind: CloudStorageKind) async throws {
        _ = try await cloud.call("POST", "/api/storage/move", body: ["to": kind.rawValue])
        wantsCloudflare = false
        UserDefaults.standard.set(true, forKey: Self.movingKey)
        try await refreshListing()
        resumeMoveIfNeeded()
    }

    /// Carries on with a switch this Mac started, after Screens opens again or the internet comes back.
    func resumeMoveIfNeeded() {
        guard moveTask == nil, place?.movingTo != nil, cloud.settings.owner, UserDefaults.standard.bool(forKey: Self.movingKey) else { return }
        continueMove()
    }

    /// Continue, for a switch another Mac started and didn't finish.
    func continueMove() {
        guard moveTask == nil, let from = place?.kind, let to = place?.movingTo else { return }
        UserDefaults.standard.set(true, forKey: Self.movingKey)
        moveTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    try await self.move(from: from, to: to)
                    UserDefaults.standard.set(false, forKey: Self.movingKey)
                    break
                } catch is CancellationError {
                    break
                } catch {
                    guard !Task.isCancelled else { break }
                    if case CloudTransferProblem.full = error {
                        // The space check already said how much is needed.
                        if self.message == nil { self.message = error.localizedDescription }
                        break
                    }
                    self.message = error.localizedDescription
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.moveTask = nil
            self.moveProgress = nil
        }
    }

    /// Stops switching and keeps the storage in use. What was already copied is removed again.
    func cancelMove() async throws {
        guard cloud.settings.owner else { throw ownerOnly }
        guard let to = place?.movingTo else { throw StudioError("Storage isn't being switched.") }
        moveTask?.cancel()
        moveTask = nil
        moveProgress = nil
        message = nil
        UserDefaults.standard.set(false, forKey: Self.movingKey)
        _ = try await cloud.call("POST", "/api/storage/move", body: ["to": NSNull()])
        try await empty(to)
        try await refreshListing()
    }

    private func storedFiles(in kind: CloudStorageKind) async throws -> (files: [String: CloudMediaFile], free: Int64?) {
        let result = try await cloud.call("GET", "/api/media?include_deleted=1&storage=\(kind.rawValue)") as? JSONRecord ?? [:]
        if let problem = result["unavailable"] as? String { throw StudioError(problem) }
        let known = Set(cloud.workspaces.map(\.id))
        // Files left by deleted workspaces stay behind and go when the old storage is emptied.
        let files = (result["objects"] as? [JSONRecord] ?? []).compactMap { CloudMediaFile($0) }.filter { known.contains($0.workspaceID) }
        let quota = result["quota"] as? JSONRecord
        let free = (quota?["limit_bytes"] as? NSNumber).map { $0.int64Value - ((quota?["used_bytes"] as? NSNumber)?.int64Value ?? 0) }
        return (Dictionary(files.map { ($0.id, $0) }) { first, _ in first }, free)
    }

    private func move(from: CloudStorageKind, to: CloudStorageKind) async throws {
        message = nil
        try await cloud.refreshWorkspaces()
        // Other computers may add files while this runs, so it looks again until nothing is left to copy.
        while true {
            try Task.checkCancellation()
            let old = try await storedFiles(in: from).files
            let new = try await storedFiles(in: to)
            let left = old.values.filter { new.files[$0.id]?.byteCount != $0.byteCount }.sorted { $0.byteCount < $1.byteCount }
            moveProgress = (old.count - left.count, old.count)
            if left.isEmpty { break }
            let needed = left.reduce(Int64(0)) { $0 + $1.byteCount }
            // Cloudflare's free amount isn't a limit; Drive's is.
            if to == .googleDrive, let free = new.free, free < needed {
                let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file) }
                message = "Google Drive has \(size(free)) free, and these files need \(size(needed)). Get more storage, then choose Continue."
                throw CloudTransferProblem.full
            }
            for file in left {
                try Task.checkCancellation()
                let cached = CloudMediaCache.cachedFile(id: file.mediaID, mimeType: file.mimeType)
                let temporary = cached == nil ? try await fetch(file, from: from) : nil
                defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
                guard let source = cached ?? temporary else { continue }
                try await upload(CloudMediaUpload(workspaceID: file.workspaceID, mediaID: file.mediaID, name: file.name, mimeType: file.mimeType, file: source), to: to)
                moveProgress = ((moveProgress?.done ?? 0) + 1, old.count)
            }
            transfer = nil
        }
        try Task.checkCancellation()
        _ = try await cloud.call("POST", "/api/storage/finish-move", body: [:] as JSONRecord)
        message = nil
        try await refreshListing()
        try await empty(from)
        try await refreshListing()
        requestSync()
    }

    /// Empties storage nothing uses any more, some files at a time.
    private func empty(_ kind: CloudStorageKind) async throws {
        for _ in 0..<200 {
            let result = try await cloud.call("POST", "/api/storage/clean", body: ["storage": kind.rawValue]) as? JSONRecord
            if (result?["remaining"] as? NSNumber)?.intValue ?? 0 == 0 { return }
        }
    }

    // MARK: Commands

    static func registerStorage(in store: StudioStore) {
        let media = CloudMedia.shared
        let none = CommandField.structure([])
        store.registerNativeAsyncTool(name: "choose_cloud_storage", description: "Choose where the cloud setup keeps its media, for everyone in it, as the buttons under Media in Settings › Cloud do. google_drive opens Google's sign-in page, where the person picks an account and allows Screens to keep its files in Drive's hidden app area; cloudflare is turn_on_cloud_media. A new setup syncs nothing until this is chosen. When the files are already in the other storage it switches: this Mac copies every file across, checks them all, and then switches everyone over and empties the old storage (get_cloud_media_status reports switching_to and switching_progress). Ask before switching. Needs a Mac signed in to Cloudflare.",
                                      inputs: CommandField.structure([CommandField("storage", "string", "Where to keep media.", choices: CloudStorageKind.allCases.map(\.rawValue))])) { args in
            guard let kind = CloudStorageKind(rawValue: args["storage"] as? String ?? "") else { throw StudioError("Choose google_drive or cloudflare.") }
            try await media.choose(kind)
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "sign_in_to_google_drive", description: "Open Google's sign-in page again after Google ended the sign-in (google_signed_out in get_cloud_media_status), as Sign In to Google… does. The sign-in is kept by the setup's own cloud services and never returned. Signing in with a different Google account than the files are in is refused unless replace_account is true; computers then send their files to the new account, and the old account keeps its copies.",
                                      inputs: CommandField.structure([CommandField("replace_account", "boolean", "Use a different Google account than before. Default false. Ask first.", required: false)])) { args in
            try await media.connectGoogle(replacing: args["replace_account"] as? Bool ?? false)
            return media.statusRecord
        }
        store.registerNativeTool(name: "continue_storage_switch", description: "Carry on copying files to the other storage on this Mac, as Continue does, when the Mac that started the switch isn't around or stopped because the storage was full.",
                                 inputs: none) { _ in
            guard media.cloud.settings.owner else { throw media.ownerOnly }
            guard media.place?.movingTo != nil else { throw StudioError("Storage isn't being switched.") }
            media.message = nil
            media.continueMove()
            return media.statusRecord
        }
        store.registerNativeAsyncTool(name: "cancel_storage_switch", description: "Stop switching storage and keep using the storage in use now, as Cancel beside the progress does. Files already copied to the other storage are removed from it.",
                                      inputs: none) { _ in
            try await media.cancelMove()
            return media.statusRecord
        }
        store.registerNativeTool(name: "open_google_storage_page", description: "Open Google's storage page in this Mac's browser, as Get More Storage… does. Buying storage stays the person's decision on Google's own page.",
                                 inputs: none, outputSchema: CommandField.structure([CommandField("url", "string", "The page opened.")])) { _ in
            media.open(CloudMedia.googleStoragePage)
            return ["url": CloudMedia.googleStoragePage.absoluteString]
        }
    }
}
