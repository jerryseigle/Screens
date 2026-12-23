import SwiftUI

/// Settings › Remote Control: whether others can run this computer's service from anywhere, from Screens on another
/// Mac or from Screens Web in a browser, and whether they see its cameras. It is the home for control from elsewhere,
/// apart from the account in Settings › Cloud. Every control runs a command.
struct RemoteControlSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var addOn = LiveVideoAddOn.shared
    @ObservedObject private var phone = PhoneLayout.shared

    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        store.dispatch(name, args) { account.report($0, title: "Couldn't change Remote Control") }
    }

    var body: some View {
        Form {
            if PhoneLayout.isPhone {
                Section {
                    Toggle(isOn: Binding(get: { phone.showsDisplay }, set: { perform("set_phone_display_visible", ["visible": $0]) })) {
                        Text("Show display on remote")
                        Text("Show the display at the top of every page. Turn it off for more room.")
                    }
                }
            }
            Section {
                Toggle(isOn: Binding(get: { account.settings.remoteControl }, set: { perform("set_remote_control", ["enabled": $0]) })) {
                    Text("Let others run this Mac")
                    Text("People in this workspace can run the service on this Mac from anywhere, as if they were here.")
                }
                .disabled(!account.isSignedIn)
                Toggle(isOn: Binding(get: { account.settings.remoteVideo }, set: { perform("set_remote_video", ["enabled": $0]) })) {
                    Text("Show them live video")
                    Text("They also see this Mac's cameras and other video inputs, as small moving pictures in their Video tab.")
                }
                .disabled(!account.isSignedIn || !account.settings.remoteControl)
                if account.isSignedIn {
                    DisclosureGroup(isExpanded: Binding(get: { addOn.explained }, set: { perform("explain_live_video", ["visible": $0]) })) {
                        blocked
                    } label: {
                        Text("If a network blocks live video")
                    }
                } else {
                    LabeledContent {
                        Button("Open Cloud Settings") { run("open_settings", ["page": SettingsPage.cloud.rawValue]) }
                    } label: {
                        Text("Needs Screens Cloud")
                        Text("Sign in or make an account in Settings › Cloud.")
                    }
                }
            } footer: {
                Text("They choose this Mac at the top of their Display panel, in Screens on another Mac. Screens Web, in a browser, can take slides, step and clear. It works while Screens is open here with the workspace open. If the internet drops, this Mac keeps showing what is up.")
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(SettingsRowStyle())
    }

    /// One column, so the explanation and the add-on under it line up.
    private var blocked: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Live video goes straight from this Mac to theirs, and that's free. Connections vary with your networks, and some, often at offices and schools, block it. Running the service still works.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let info = addOn.info {
                LabeledContent {
                    if info.active { Text("On").foregroundStyle(.secondary) }
                    else if info.available { Button("See Add-on…") { perform("open_cloud_website", ["page": "billing"]) } }
                } label: {
                    Text(info.name)
                    Text(info.active ? "\(info.hoursUsed) of \(info.hours) hours used this month."
                         : info.available ? "An add-on that carries video through a blocked network, up to \(info.hours) hours a month. It costs \(info.priceText) and is paid for before it's used."
                         : "An add-on that carries video through a blocked network isn't available yet.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
