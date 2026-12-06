import SwiftUI

/// Settings › Remote Control: whether Screens Web, the browser version served by Screens Cloud, can run this
/// computer's service from anywhere. It is the home for control from a browser or a phone, apart from setting up
/// Screens Cloud in Settings › Cloud. Every control runs a command.
struct RemoteControlSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var cloud = ScreensCloud.shared

    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        cloud.dismissProblem()
        store.dispatch(name, args) { cloud.report($0.localizedDescription, title: "Couldn't change Screens Web") }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { cloud.settings.remoteControl }, set: { perform("set_remote_control", ["enabled": $0]) })) {
                    Text("Let Screens Web run this Mac")
                    Text("Screens Web can take slides, step and clear layers on this computer's displays from any browser.")
                }
                .disabled(!cloud.isJoined)
                if !cloud.isJoined {
                    LabeledContent {
                        Button("Open Cloud Settings") { run("open_settings", ["page": SettingsPage.cloud.rawValue]) }
                    } label: {
                        Text("Needs Screens Cloud")
                        Text("Screens Web runs in your church's Cloudflare account. Set it up or join with a code in Settings › Cloud.")
                    }
                }
            } header: {
                Text("Screens Web")
            } footer: {
                Text("Screens Web is a light version of Screens in a browser for preparing and running services from anywhere. Running works only while Screens is open on this Mac with the workspace open.")
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(SettingsRowStyle())
    }
}
