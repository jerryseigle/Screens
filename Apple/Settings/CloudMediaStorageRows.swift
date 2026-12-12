import SwiftUI

/// Images, videos and audio in Settings › Cloud. Until an owner chooses, it offers Google Drive and Cloudflare with a line
/// about each. After that it shows where the files are kept, how many are ready, the space used, anything to fix,
/// the stored files, and Recently Deleted. Every control runs a command from CloudMedia or ScreenChoices.
struct CloudMediaStorageRows: View {
    let page: ScreenChoices.CloudPage
    let setPage: (JSONRecord) -> Void
    let perform: (String, JSONRecord) -> Void
    @ObservedObject private var media = CloudMedia.shared
    @ObservedObject private var cloud = ScreensCloud.shared

    var body: some View {
        Group {
            if let place = media.place, place.kind != nil { onRows(place) }
            else if cloud.settings.owner { chooser }
            else { row("photo.on.rectangle.angled", "Media doesn't sync yet", ["Storage is chosen on a Mac signed in to Cloudflare."]) }
        }
        .task { perform("check_cloud_media", [:]) }
    }

    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// A row styled as the page's others: an icon, the title with its lines beneath, and the control on the right.
    private func row(_ symbol: String, _ title: String, _ lines: [String], color: Color = .secondary, busy: Bool = false,
                     @ViewBuilder control: () -> some View = { EmptyView() }) -> some View {
        LabeledContent {
            control()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    ForEach(lines, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
                }
            } icon: {
                if busy { ProgressView().controlSize(.small) } else { Image(systemName: symbol).foregroundStyle(color) }
            }
        }
    }

    // MARK: Choosing

    private var waiting: Bool { media.turningOn || media.waitingFor != nil }

    @ViewBuilder private var chooser: some View {
        Text(cloud.settings.needsStorage == true
             ? "Choose where to keep your media: images, videos and audio. Syncing starts right after."
             : "Services and slides sync. Choose where to keep your images, videos and audio so they sync too.")
            .foregroundStyle(.secondary)
        row("externaldrive", "Google Drive", [GoogleDriveSignIn.available ? "Uses the space in your Google account. 15 GB is free." : "Not available in this copy of Screens yet."]) {
            Button("Use Google Drive…") { perform("choose_cloud_storage", ["storage": "google_drive"]) }
                .buttonStyle(.borderedProminent)
                .disabled(!GoogleDriveSignIn.available || waiting || cloud.progress != nil)
        }
        cloudflareChoice
        if let message = media.message { Text(message).font(.callout).foregroundStyle(.secondary) }
    }

    private var cloudflareChoice: some View {
        row("cloud", "Cloudflare", cloudflareLines, busy: waiting) {
            if media.waitingFor != nil, !media.turningOn {
                Button("Stop Waiting") { perform("stop_waiting_for_cloudflare_card", [:]) }
            } else {
                Button("Activate Storage") { perform("choose_cloud_storage", ["storage": "cloudflare"]) }
                    .disabled(media.turningOn || cloud.progress != nil)
            }
        }
    }

    /// What it costs, or the one thing to do on Cloudflare's page now.
    private var cloudflareLines: [String] {
        if media.turningOn, let progress = cloud.progress { return [progress] }
        switch media.waitingFor {
        case .r2: return ["On Cloudflare's page, choose “Add R2 subscription to my account.” Screens finishes the rest."]
        case .card: return ["Add a card on Cloudflare's page. Screens finishes the rest."]
        case nil: return ["Free up to 10 GB a month. Cloudflare asks for a card to activate."]
        }
    }

    // MARK: On

    @ViewBuilder private func onRows(_ place: CloudStoragePlace) -> some View {
        let kind = place.kind ?? .cloudflare
        row(healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", "Images, videos and audio", onLines(place, kind), color: healthy ? .green : .orange) {
            Button("Sync Now") { perform("sync_media_now", [:]) }
                .disabled(cloud.settings.workspaceID == nil || cloud.settings.syncPaused)
        }
        problems(place, kind)
        space(kind)
        if let transfer = media.transfer {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(transfer.upload ? "Uploading" : "Downloading") \(transfer.name)…").font(.callout)
                if transfer.total > 0 { ProgressView(value: Double(transfer.sent), total: Double(transfer.total)).controlSize(.small) }
            }
        }
        if let to = place.movingTo { moving(to) }
        storedFiles
        recentlyDeleted
        if cloud.settings.owner, place.movingTo == nil { switchRow(kind) }
    }

    private var healthy: Bool { media.unavailable == nil && media.place?.googleSignedOut != true && !media.storageFull && media.missingCount == 0 }

    private func onLines(_ place: CloudStoragePlace, _ kind: CloudStorageKind) -> [String] {
        var first = [kind.title]
        if kind == .googleDrive, let account = place.googleAccount { first.append(account) }
        var lines = [first.joined(separator: " · ")]
        if cloud.settings.workspaceID == nil { lines.append("Open a workspace to sync.") }
        else if let readiness = media.readiness { lines.append(readiness) }
        if let message = media.message, !media.storageFull { lines.append(message) }
        return lines
    }

    /// Each thing that needs someone, with the button that fixes it.
    @ViewBuilder private func problems(_ place: CloudStoragePlace, _ kind: CloudStorageKind) -> some View {
        if kind == .googleDrive, place.googleSignedOut {
            row("person.crop.circle.badge.exclamationmark", "Sign in to Google again",
                [cloud.settings.owner ? "Google ended the sign-in. Services and slides still sync." : "Services and slides still sync. Sign in on a Mac signed in to Cloudflare."], color: .orange) {
                if cloud.settings.owner { Button("Sign In to Google…") { perform("sign_in_to_google_drive", [:]) } }
            }
        } else if let unavailable = media.unavailable {
            row("exclamationmark.triangle", "Can't reach \(kind.title)", [unavailable], color: .orange)
        }
        if media.storageFull {
            row("externaldrive.badge.exclamationmark", "Your storage is full", ["Services and slides still sync. Get more storage, or delete media you don't need."], color: .orange)
        }
        if media.missingCount > 0 {
            row("questionmark.folder", media.missingCount == 1 ? "1 file is missing" : "\(media.missingCount) files are missing",
                ["They were removed outside Screens. They come back when a computer that has them opens Screens."], color: .orange)
        }
    }

    @ViewBuilder private func space(_ kind: CloudStorageKind) -> some View {
        if media.unavailable == nil {
            LabeledContent {
                if kind == .googleDrive { Button("Get More Storage…") { perform("open_google_storage_page", [:]) } }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    if let limit = media.quotaLimit, limit > 0 {
                        Text(kind == .googleDrive ? "\(Self.size(media.quotaUsed)) of \(Self.size(limit)) used" : "\(Self.size(media.quotaUsed)) of \(Self.size(limit)) free used")
                        ProgressView(value: min(1, Double(media.quotaUsed) / Double(limit))).frame(maxWidth: 320)
                    } else {
                        Text("\(Self.size(media.quotaUsed)) used")
                    }
                    if kind == .googleDrive {
                        Text("Screens uses \(Self.size(media.totalBytes)). The rest is your mail, Google Photos and other files.").font(.callout).foregroundStyle(.secondary)
                    } else if media.totalBytes > CloudMedia.freeBytes {
                        let cost = Double(media.totalBytes - CloudMedia.freeBytes) / 1_000_000_000 * CloudMedia.pricePerGB
                        Text("About \(cost.formatted(.currency(code: "USD"))) a month past the free 10 GB.").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Switching

    @ViewBuilder private func switchRow(_ kind: CloudStorageKind) -> some View {
        let other: CloudStorageKind = kind == .googleDrive ? .cloudflare : .googleDrive
        row(other == .googleDrive ? "externaldrive" : "cloud", "Keep them in \(other.title) instead",
            other == .cloudflare && waiting ? cloudflareLines
                : [other == .googleDrive && !GoogleDriveSignIn.available ? "Not available in this copy of Screens yet." : "Screens copies everything across first."],
            busy: other == .cloudflare && waiting) {
            if other == .cloudflare, media.waitingFor != nil, !media.turningOn {
                Button("Stop Waiting") { perform("stop_waiting_for_cloudflare_card", [:]) }
            } else {
                Button("Switch…") { setPage(["prompt": "switch_storage", "prompt_target": other.rawValue]) }
                    .disabled(waiting || cloud.progress != nil || (other == .googleDrive && !GoogleDriveSignIn.available))
            }
        }
    }

    @ViewBuilder private func moving(_ to: CloudStorageKind) -> some View {
        row("arrow.left.arrow.right", "Moving to \(to.title)", [movingDetail], busy: media.moveTask != nil) {
            if cloud.settings.owner {
                HStack {
                    if media.moveTask == nil { Button("Continue") { perform("continue_storage_switch", [:]) } }
                    Button("Cancel") { perform("cancel_storage_switch", [:]) }
                }
            }
        }
        if let progress = media.moveProgress, progress.total > 0 {
            ProgressView(value: Double(min(progress.done, progress.total)), total: Double(progress.total)).controlSize(.small)
        }
    }

    private var movingDetail: String {
        if let progress = media.moveProgress { return "\(progress.done) of \(progress.total) files copied. Everything keeps working meanwhile." }
        return media.moveTask == nil ? "Waiting for the Mac that started it, or choose Continue here." : "Checking what's left to copy…"
    }

    // MARK: Files

    private var storedFiles: some View {
        DisclosureGroup("Files in the cloud (\(media.files.count))", isExpanded: Binding(get: { page.mediaFilesOpen }, set: { setPage(["media_files_open": $0]) })) {
            if media.files.isEmpty {
                Text("Nothing is stored yet. Images, videos and audio in an open workspace upload on their own.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(media.files) { file in
                LabeledContent {
                    Button("Delete…") { setPage(["prompt": "delete_cloud_media", "prompt_target": file.id]) }
                } label: {
                    Text(file.name)
                    Text(fileDetail(file))
                }
            }
            if !media.files.isEmpty {
                HStack {
                    Spacer()
                    Button("Delete Unused…") { setPage(["prompt": "delete_unused_cloud_media"]) }
                        .disabled(media.unusedFiles().isEmpty)
                }
            }
        }
    }

    private func fileDetail(_ file: CloudMediaFile) -> String {
        var parts = [Self.size(file.byteCount)]
        if let workspace = cloud.workspaces.first(where: { $0.id == file.workspaceID }) { parts.append(workspace.name) }
        else { parts.append("From a deleted workspace") }
        if media.isUsed(file) == false { parts.append("Not used") }
        return parts.joined(separator: " · ")
    }

    private var recentlyDeleted: some View {
        DisclosureGroup("Recently Deleted (\(media.recentlyDeleted.count))", isExpanded: Binding(get: { page.deletedOpen }, set: { setPage(["deleted_open": $0]) })) {
            if media.recentlyDeleted.isEmpty {
                Text("Media you delete waits here for 30 days, on every computer.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(media.recentlyDeleted) { item in
                LabeledContent {
                    HStack {
                        Button("Restore") { perform("restore_deleted_media", ["media_id": item.mediaID]) }
                            .disabled(item.workspaceID != cloud.settings.workspaceID)
                            .help(item.workspaceID == cloud.settings.workspaceID ? "Put it back in the media list and on its slides" : "Open its workspace to restore it")
                        if cloud.settings.owner { Button("Delete Now…") { setPage(["prompt": "delete_media_now", "prompt_target": item.id]) } }
                    }
                } label: {
                    Text(item.name)
                    Text([Self.size(item.byteCount), cloud.workspaces.first { $0.id == item.workspaceID }?.name, item.deletedBy.isEmpty ? nil : "Deleted by \(item.deletedBy)",
                          item.daysLeft == 1 ? "1 day left" : "\(item.daysLeft) days left"].compactMap { $0 }.joined(separator: " · "))
                }
            }
        }
    }
}
