import SwiftUI

/// Settings › Remote Control: whether Screens Web, the browser version served by Screens Cloud, can run this
/// computer's service from anywhere. It is the home for control from a browser or a phone, apart from the account in
/// Settings › Cloud. Every control runs a command.
struct RemoteControlSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var account = CloudAccount.shared

    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        store.dispatch(name, args) { account.report($0, title: "Couldn't change Screens Web") }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { account.settings.remoteControl }, set: { perform("set_remote_control", ["enabled": $0]) })) {
                    Text("Let Screens Web run this Mac")
                    Text("Screens Web can take slides, step and clear layers on this computer's displays from any browser.")
                }
                .disabled(!account.isSignedIn)
                if !account.isSignedIn {
                    LabeledContent {
                        Button("Open Cloud Settings") { run("open_settings", ["page": SettingsPage.cloud.rawValue]) }
                    } label: {
                        Text("Needs Screens Cloud")
                        Text("Sign in or make an account in Settings › Cloud.")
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
