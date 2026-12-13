import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings › Remote Control: whether others can run this computer's service from anywhere, from Screens on another
/// Mac or from Screens Web in a browser, and whether they see its cameras. It is the home for control from elsewhere,
/// apart from the account in Settings › Cloud. Every control runs a command.
struct RemoteControlSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var addOn = LiveVideoAddOn.shared
    @ObservedObject private var webRemote = WebRemote.shared

    private func perform(_ name: String, _ args: JSONRecord = [:]) {
        store.dispatch(name, args) { account.report($0, title: "Couldn't change Remote Control") }
    }

    var body: some View {
        Form {
            webRemoteSection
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

    // MARK: TEMPORARY (branch remote-control-temp-dec13, never merged into main): the web remote on this network

    @ViewBuilder private var webRemoteSection: some View {
        Section {
            Toggle(isOn: Binding(get: { webRemote.enabled }, set: { run("set_web_remote", ["enabled": $0]) })) {
                Text("Web remote")
                Text("Run this Mac from a phone, tablet or computer on the same network. No cloud or account needed.")
            }
            if webRemote.enabled {
                if let address = webRemote.addresses.first {
                    HStack(alignment: .top, spacing: 16) {
                        if let qr = Self.qrCode(webRemote.scanAddress ?? address) {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width: 132, height: 132)
                                .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 8))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Scan with a phone's camera, or open this address in a browser:").font(.callout).foregroundStyle(.secondary)
                            Text(address).font(.system(size: 17, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                            ForEach(webRemote.addresses.dropFirst(), id: \.self) { other in
                                Text("Also: " + other).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            if webRemote.asksForCode {
                                Text("Code: " + webRemote.code).font(.system(size: 17, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    Toggle(isOn: Binding(get: { webRemote.asksForCode }, set: { run("set_web_remote", ["asks_for_code": $0]) })) {
                        Text("Ask for a code")
                        Text("Each phone enters the code once. Turn this on when others use the same Wi-Fi.")
                    }
                } else if let problem = webRemote.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                } else {
                    Text(webRemote.port == nil ? "Starting…" : "Connect this Mac to a network to use the remote.").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("On this network")
        } footer: {
            if webRemote.enabled, let port = webRemote.port, port != WebRemote.preferredPort {
                Text("Port \(String(WebRemote.preferredPort)) is in use by another app, so the remote is on port \(String(port)) for now.")
            }
        }
    }

    private static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let representation = NSCIImageRep(ciImage: output.transformed(by: CGAffineTransform(scaleX: 8, y: 8)))
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}
