import SwiftUI

/// Settings › Remote Control: whether Screens Web, the browser version served by Screens Cloud, can run this
/// computer's service from anywhere. It is the home for control from a browser or a phone, apart from setting up
/// Screens Cloud in Settings › Cloud. Every control runs a command.
struct RemoteControlSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var cloud = ScreensCloud.shared
    @ObservedObject private var webRemote = WebRemote.shared

    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        cloud.dismissProblem()
        store.dispatch(name, args) { cloud.report($0.localizedDescription, title: "Couldn't change Screens Web") }
    }

    var body: some View {
        Form {
            webRemoteSection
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

    // TEMPORARY (branch remote-control-temp-dec6th, never merged into main): the local web remote. It has no
    // command on purpose, because the feature is temporary.
    @ViewBuilder private var webRemoteSection: some View {
        Section {
            Toggle(isOn: Binding(get: { webRemote.enabled }, set: { webRemote.setEnabled($0) })) {
                Text("Web remote")
                Text("Control slides, timers, audio, Looks and layers from a phone or tablet on this network. No cloud or account needed.")
            }
            if webRemote.enabled {
                if let address = webRemote.addresses.first {
                    HStack(alignment: .top, spacing: 16) {
                        if let qr = CloudSettingsPage.qrCode(address) {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width: 132, height: 132)
                                .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 8))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Scan with your phone's camera, or open this address in a browser:").font(.callout).foregroundStyle(.secondary)
                            Text(address).font(.system(size: 17, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                            ForEach(webRemote.addresses.dropFirst(), id: \.self) { other in
                                Text("Also: " + other).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            Text("The phone or tablet must be on the same network as this Mac.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                } else if let problem = webRemote.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                } else {
                    Text(webRemote.port == nil ? "Starting…" : "Connect this Mac to a network to use the remote.").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("On this network")
        } footer: {
            if webRemote.enabled, let port = webRemote.port {
                Text(port == WebRemote.preferredPort ? "The remote always uses port \(String(port)), so the address stays the same."
                     : "Port \(String(WebRemote.preferredPort)) is in use by another app, so the remote is on port \(String(port)) for now.")
            }
        }
    }
}
