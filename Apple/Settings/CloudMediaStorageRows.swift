import SwiftUI

/// Media storage in the Cloudflare section of Settings › Cloud: a drop-down whose title says at a glance whether photos
/// and videos sync. Opened, it explains why syncing them needs Cloudflare R2 (and a card on file), turns it on, and
/// shows the space used against the free 10 GB, what is uploading or downloading, and the stored files with a way to
/// remove them. Every control runs a command from CloudMedia or ScreenChoices.
struct CloudMediaStorageRows: View {
    let page: ScreenChoices.CloudPage
    let setPage: (JSONRecord) -> Void
    let perform: (String, JSONRecord) -> Void
    @ObservedObject private var media = CloudMedia.shared
    @ObservedObject private var cloud = ScreensCloud.shared

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { page.mediaOpen }, set: { setPage(["media_open": $0]) })) {
            if media.enabled == true { onRows } else { offRows }
        } label: {
            LabeledContent {
                EmptyView()
            } label: {
                if media.enabled == true {
                    Label { Text("Media storage") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                } else {
                    // Orange, not red: red is kept for what is live.
                    Label { Text("Media storage") } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                }
                Text(summary)
            }
        }
        .task { perform("check_cloud_media", [:]) }
    }

    /// One line under the title, so the state shows with the drop-down closed.
    private var summary: String {
        if media.enabled == true {
            return "On · \(Self.size(media.totalBytes)) of \(Self.size(CloudMedia.freeBytes)) free used"
        }
        switch media.storage {
        case .needsR2: return "Off · Photos and videos need a card on file with Cloudflare to sync"
        case .needsPermission: return "Off · Sign in again to let Screens use R2 storage"
        case .ready: return "Off · Ready to turn on"
        case .unknown: return "Off · Photos and videos don't sync yet"
        }
    }

    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    // MARK: Off

    @ViewBuilder private var offRows: some View {
        LabeledContent {
            offButtons
        } label: {
            Text("Photos and videos don't sync yet")
            Text(offDetail)
        }
        VStack(alignment: .leading, spacing: 6) {
            Label("Syncing media needs a card on file with Cloudflare", systemImage: "creditcard")
                .font(.callout.weight(.semibold))
            Text("Photos and videos are kept in Cloudflare's storage, called R2. Cloudflare asks for a credit card or PayPal before it turns on R2, even though the first 10 GB each month are free. Your church is only charged if it stores more than that, about 1.5¢ for each extra GB a month. Everything else in Screens Cloud stays free, with no card.")
                .font(.callout).foregroundStyle(.secondary)
            Text("In Cloudflare, open R2 Object Storage and choose “Add R2 subscription to my account”. It shows Total Due Now: $0.00.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        if media.turningOn, let progress = cloud.progress {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(progress).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var offButtons: some View {
        if cloud.isSignedInToCloudflare && cloud.settings.owner {
            HStack {
                switch media.storage {
                case .needsR2:
                    Button("Open Cloudflare…") { perform("open_cloudflare_r2_page", [:]) }
                    Button("Check Again") { perform("check_cloud_media", [:]) }
                case .needsPermission:
                    Button("Sign In Again…") { perform("sign_in_to_cloudflare", [:]) }
                case .ready:
                    Button("Turn On Media Sync") { perform("turn_on_cloud_media", [:]) }.disabled(media.turningOn)
                case .unknown:
                    Button("Check Again") { perform("check_cloud_media", [:]) }
                }
            }
        }
    }

    private var offDetail: String {
        guard cloud.isSignedInToCloudflare && cloud.settings.owner else {
            return "Turn it on from a Mac signed in to Cloudflare. Until then, each computer keeps its own photos and videos."
        }
        switch media.storage {
        case .needsR2: return "Add R2 in Cloudflare first, then choose Check Again."
        case .needsPermission: return "Sign in again and allow Workers R2 Storage on Cloudflare's page."
        case .ready: return "R2 is on in your Cloudflare account. Turn on media sync to use it."
        case .unknown: return "Screens is checking your Cloudflare account."
        }
    }

    // MARK: On

    @ViewBuilder private var onRows: some View {
        LabeledContent {
            Button("Sync Media Now") { perform("sync_media_now", [:]) }
                .disabled(cloud.settings.workspaceID == nil || cloud.settings.syncPaused)
        } label: {
            Text("Photos and videos sync")
            Text(onDetail)
        }
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(min(media.totalBytes, CloudMedia.freeBytes)), total: Double(CloudMedia.freeBytes))
            Text("\(Self.size(media.totalBytes)) of \(Self.size(CloudMedia.freeBytes)) free used · \(media.files.count) \(media.files.count == 1 ? "file" : "files")")
                .font(.callout).foregroundStyle(.secondary)
            if media.totalBytes > CloudMedia.freeBytes {
                let cost = Double(media.totalBytes - CloudMedia.freeBytes) / 1_000_000_000 * CloudMedia.pricePerGB
                Text("Over the free amount by \(Self.size(media.totalBytes - CloudMedia.freeBytes)): about \(cost.formatted(.currency(code: "USD"))) a month.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        if let transfer = media.transfer {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(transfer.upload ? "Uploading" : "Downloading") \(transfer.name)…").font(.callout)
                if transfer.total > 0 { ProgressView(value: Double(transfer.sent), total: Double(transfer.total)).controlSize(.small) }
            }
        }
        if let message = media.message {
            Label(message, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.callout)
        }
        DisclosureGroup("Files in the cloud (\(media.files.count))", isExpanded: Binding(get: { page.mediaFilesOpen }, set: { setPage(["media_files_open": $0]) })) {
            if media.files.isEmpty {
                Text("Nothing is stored yet. Photos and videos in an open workspace upload on their own.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(media.files) { file in
                LabeledContent {
                    Button("Delete…") { setPage(["prompt": "delete_cloud_media", "prompt_target": file.id]) }
                } label: {
                    Text(file.name)
                    Text(fileDetail(file))
                }
            }
            HStack {
                Spacer()
                Button("Delete Unused…") { setPage(["prompt": "delete_unused_cloud_media"]) }
                    .disabled(media.unusedFiles().isEmpty)
            }
        }
        Text("Cloudflare includes 10 GB of R2 storage free each month across your account. Past that it costs about 1.5¢ per GB a month, billed by Cloudflare.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private var onDetail: String {
        if cloud.settings.workspaceID == nil { return "Open a workspace to sync its photos and videos." }
        let waiting = media.waitingUploads + media.waitingDownloads
        if waiting > 0 { return "\(waiting) waiting to sync." }
        return "Each workspace's photos and videos are kept in your church's Cloudflare R2 storage."
    }

    private func fileDetail(_ file: CloudMediaFile) -> String {
        var parts = [Self.size(file.byteCount)]
        if let workspace = cloud.workspaces.first(where: { $0.id == file.workspaceID }) { parts.append(workspace.name) }
        else { parts.append("From a deleted workspace") }
        if media.isUsed(file) == false { parts.append("Not used") }
        return parts.joined(separator: " · ")
    }
}
