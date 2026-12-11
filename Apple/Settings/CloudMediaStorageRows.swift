import SwiftUI

/// Media storage in the Cloudflare section of Settings › Cloud, always open: one row saying in a line or two whether
/// photos and videos sync, with Activate Storage on the same line while it is off. Once on, it shows the space used,
/// what is uploading or downloading, and the stored files with a way to remove them. Every control runs a command
/// from CloudMedia or ScreenChoices.
struct CloudMediaStorageRows: View {
    let page: ScreenChoices.CloudPage
    let setPage: (JSONRecord) -> Void
    let perform: (String, JSONRecord) -> Void
    @ObservedObject private var media = CloudMedia.shared
    @ObservedObject private var cloud = ScreensCloud.shared

    var body: some View {
        Group {
            if media.enabled == true { onRows } else { offRow }
        }
        .task { perform("check_cloud_media", [:]) }
    }

    /// The title with its lines beneath, styled as a Settings row's title and detail.
    private func titled(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Media storage")
            ForEach(lines, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
        }
    }

    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private var canActivate: Bool { cloud.settings.owner }
    private var busy: Bool { media.turningOn || media.waitingFor != nil }

    // MARK: Off

    private var offRow: some View {
        LabeledContent {
            if canActivate { offButton }
        } label: {
            Label {
                titled(offLines)
            } icon: {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var offButton: some View {
        if media.waitingFor != nil, !media.turningOn {
            Button("Stop Waiting") { perform("stop_waiting_for_cloudflare_card", [:]) }
        } else if media.storage != .unknown {
            Button("Activate Storage") { perform("turn_on_cloud_media", [:]) }
                .buttonStyle(.borderedProminent)
                .disabled(media.turningOn)
        }
    }

    /// One or two short lines under the title: what it is and what it costs, or the one thing to do now.
    private var offLines: [String] {
        if media.turningOn, let progress = cloud.progress { return [progress] }
        switch media.waitingFor {
        case .r2: return ["On Cloudflare's page, choose “Add R2 subscription to my account.” Screens finishes the rest."]
        case .card: return ["Add a card on Cloudflare's page. Screens finishes the rest."]
        case nil: break
        }
        var lines: [String]
        if !canActivate {
            lines = ["Sync photos and videos to every computer.", "Activate it on the Mac that set up Screens Cloud."]
        } else if media.storage == .unknown {
            lines = ["Checking…"]
        } else {
            lines = ["Sync photos and videos to every computer.", "Free up to 10 GB a month. Cloudflare asks for a card to activate."]
        }
        if let message = media.message { lines.append(message) }
        return lines
    }

    // MARK: On

    @ViewBuilder private var onRows: some View {
        LabeledContent {
            Button("Sync Now") { perform("sync_media_now", [:]) }
                .disabled(cloud.settings.workspaceID == nil || cloud.settings.syncPaused)
        } label: {
            Label {
                titled(onLines)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        if let transfer = media.transfer {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(transfer.upload ? "Uploading" : "Downloading") \(transfer.name)…").font(.callout)
                if transfer.total > 0 { ProgressView(value: Double(transfer.sent), total: Double(transfer.total)).controlSize(.small) }
            }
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
    }

    private var onLines: [String] {
        var lines = [onLine]
        if media.totalBytes > CloudMedia.freeBytes {
            let cost = Double(media.totalBytes - CloudMedia.freeBytes) / 1_000_000_000 * CloudMedia.pricePerGB
            lines.append("About \(cost.formatted(.currency(code: "USD"))) a month past the free 10 GB.")
        }
        if let message = media.message { lines.append(message) }
        return lines
    }

    private var onLine: String {
        var parts = ["On", "\(Self.size(media.totalBytes)) of \(Self.size(CloudMedia.freeBytes)) free used"]
        if cloud.settings.workspaceID == nil { parts.append("Open a workspace to sync") }
        let waiting = media.waitingUploads + media.waitingDownloads
        if waiting > 0 { parts.append("\(waiting) waiting to sync") }
        return parts.joined(separator: " · ")
    }

    private func fileDetail(_ file: CloudMediaFile) -> String {
        var parts = [Self.size(file.byteCount)]
        if let workspace = cloud.workspaces.first(where: { $0.id == file.workspaceID }) { parts.append(workspace.name) }
        else { parts.append("From a deleted workspace") }
        if media.isUsed(file) == false { parts.append("Not used") }
        return parts.joined(separator: " · ")
    }
}
