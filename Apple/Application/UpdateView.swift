import SwiftUI

/// The updates window: a new version with what's new in it, the download, and What's New in Screens.
struct UpdateView: View {
    static let size = CGSize(width: 480, height: 500)
    /// The window's own title bar already keeps this much clear above the heading.
    private static let top: CGFloat = PhoneLayout.isPhone ? 28 : 12
    @ObservedObject var updates: AppUpdates

    static func height(for phase: AppUpdates.Phase) -> CGFloat {
        [.available, .ready, .whatsNew].contains(phase) ? size.height : 240
    }

    var body: some View {
        VStack(spacing: 0) {
            heading.padding(.top, Self.top).padding(.horizontal, 24)
            Group {
                switch updates.phase {
                case .available, .ready, .whatsNew: changes
                default: status
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) { buttons }
                .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .foregroundStyle(Desk.primary)
        .background(Desk.panel)
        .preferredColorScheme(.dark)
        // Whether Screens can restart changes as displays are cleared, so it is looked at again while it matters.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in if updates.phase == .ready { updates.objectWillChange.send() } }
    }

    private var heading: some View {
        HStack(spacing: 14) {
            ScreensAppIcon.image.resizable().frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Desk.font(size: 20, weight: .semibold))
                Text(detail).font(Desk.font(size: 12, weight: .regular)).foregroundStyle(Desk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch updates.phase {
        case .idle, .checking: "Checking for updates"
        case .available: "Screens \(updates.newVersion ?? "") is here"
        case .downloading: "Downloading Screens \(updates.newVersion ?? "")"
        case .preparing: "Getting it ready"
        case .ready: "Ready to restart"
        case .installing: "Installing"
        case .upToDate: "Screens is up to date"
        case .failed: "Couldn't update Screens"
        case .whatsNew: "What's new in Screens"
        }
    }

    private var detail: String {
        switch updates.phase {
        case .available: "You have \(AboutScreens.version). Screens closes and opens again once it has downloaded\(size). Your songs, slides and settings stay as they are."
        case .downloading, .preparing: "You can keep working."
        case .ready: updates.restartReason.map { "\($0) Restart when that is finished, or the update goes in when you quit Screens." } ?? "Screens closes and opens again as the new version."
        case .installing: "Screens opens again in a moment."
        case .whatsNew: "You have version \(AboutScreens.version)."
        default: ""
        }
    }

    private var size: String { updates.downloadSize.map { " (" + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + ")" } ?? "" }

    private var changes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(updates.notes) { release in
                    VStack(alignment: .leading, spacing: 8) {
                        // One version needs no heading of its own.
                        if updates.notes.count > 1 { SectionCaption(label: "Version \(release.version)") }
                        ForEach(release.changes, id: \.self) { change in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Desk.accent).frame(width: 5, height: 5).offset(y: -2)
                                Text(change).font(Desk.font(size: 12.5, weight: .regular)).fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .background(Desk.inset, in: Desk.cardShape)
        .padding(.horizontal, 24).padding(.top, 20)
    }

    @ViewBuilder private var status: some View {
        if let message = updates.message {
            Text(message).font(Desk.font(size: 12.5, weight: .regular)).foregroundStyle(Desk.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
        } else if let progress = updates.progress {
            VStack(spacing: 8) {
                ProgressView(value: progress)
                Text("\(Int(progress * 100))%").font(Desk.font(size: 11, weight: .regular)).monospacedDigit().foregroundStyle(Desk.secondary)
            }
            .padding(.horizontal, 60)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch updates.phase {
        case .available:
            Button("Skip This Version") { updates.run("answer_update", ["choice": "skip"]) }.buttonStyle(DeskControl())
            Spacer()
            Button("Later") { updates.run("answer_update", ["choice": "later"]) }.buttonStyle(DeskControl())
            Button("Download and Install") { updates.run("answer_update", ["choice": "install"]) }.buttonStyle(DeskControl(primary: true)).keyboardShortcut(.defaultAction)
        case .ready:
            Spacer()
            Button("Later") { updates.run("answer_update", ["choice": "later"]) }.buttonStyle(DeskControl())
            Button("Restart Now") { updates.run("answer_update", ["choice": "install"]) }.buttonStyle(DeskControl(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(updates.restartReason != nil)
        case .checking, .downloading:
            Spacer()
            Button("Cancel") { updates.run("answer_update", ["choice": "cancel"]) }.buttonStyle(DeskControl())
        case .upToDate, .failed:
            Spacer()
            Button("OK") { updates.run("answer_update", ["choice": "close"]) }.buttonStyle(DeskControl(primary: true)).keyboardShortcut(.defaultAction)
        case .whatsNew:
            Spacer()
            Button("Done") { updates.run("show_whats_new", ["visible": false]) }.buttonStyle(DeskControl(primary: true)).keyboardShortcut(.defaultAction)
        case .idle, .preparing, .installing:
            Color.clear.frame(height: 28)
        }
    }
}
