import SwiftUI

/// Settings › General › Permissions: everything macOS lets Screens use only after the person at the Mac allows it, what
/// macOS says now, and one button for each. Every button runs request_permission or open_privacy_settings.
struct PermissionsSettingsPage: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        Form {
            Section {
                ForEach(SystemPermission.allCases) { row($0) }
            } footer: {
                Text("\(SystemWords.system) asks you once for each of these, and only you can allow it. After you have said no, change your answer in \(SystemWords.settingsApp).")
            }
        }
        .formStyle(.grouped)
        // Folders are the only answer macOS gives nowhere but by reading them.
        .task {
            permissions.refresh()
            await permissions.checkFolders()
        }
    }

    private func row(_ permission: SystemPermission) -> some View {
        let status = permissions.status(permission)
        return LabeledContent {
            HStack(spacing: 10) {
                if permissions.asking == permission {
                    ProgressView().controlSize(.small)
                } else {
                    Text(status.title).foregroundStyle(.secondary)
                    if status == .authorized { Image(systemName: "checkmark.circle.fill").foregroundStyle(Desk.next).accessibilityHidden(true) }
                }
                switch status {
                case .notDetermined:
                    Button(permission == .files ? "Check" : "Allow…") { run("request_permission", ["kind": permission.rawValue]) }
                        .disabled(permissions.asking != nil)
                case .denied, .restricted:
                    Button("Open \(SystemWords.settingsApp)") { run("open_privacy_settings", ["kind": permission.rawValue]) }
                    if permission.needsReopening { Button("Reopen Screens") { run("quit_screens", ["reopen": true]) } }
                case .authorized: EmptyView()
                }
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.title)
                    Text(detail(permission, status)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: permission.symbol).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("permission-" + permission.rawValue)
    }

    private func detail(_ permission: SystemPermission, _ status: SystemPermission.Status) -> String {
        if permission == .files, !permissions.blockedFolders.isEmpty {
            return "\(SystemWords.system) won’t let Screens read " + permissions.blockedFolders.joined(separator: ", ") + "."
        }
        if permission.needsReopening, status == .denied { return permission.purpose + " After allowing it, reopen Screens." }
        return permission.purpose
    }
}
