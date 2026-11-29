#if os(macOS)
import SwiftUI
import AppKit

@MainActor
enum WebRemoteHost {
    static func configure(_ store: StudioStore, serve: Bool) {
        let model = WebRemoteModel(store: store)
        let clients = WebRemoteBrowsers()
        clients.register(in: store)

        let server = WebRemoteServer.shared
        let connection = WebRemoteConnectionWindow()
        store.registerNativeTool(name: "get_web_remote_address",
                                 description: "Read the browser remote’s status, advertised URLs, selectable IP addresses, the URL encoded by the QR code, and whether the connection window is visible.",
                                 inputs: CommandField.structure([]), readOnly: true) { _ in
            connection.state(server)
        }
        store.registerNativeTool(name: "set_web_remote_connection_window",
                                 description: "Show or close the Mac window with the remote's IP address and scannable QR code.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Show the connection window when true.")])) { [weak store] args in
            guard let store else { throw StudioError("The Screens session has ended.") }
            connection.show(args["visible"] as? Bool == true, store: store, server: server)
            return connection.state(server)
        }
        store.registerNativeTool(name: "set_web_remote_connection_address",
                                 description: "Choose the local IP address to display and encode in the remote’s QR code.",
                                 inputs: CommandField.structure([CommandField("url", "string", "One of the ip_urls returned by get_web_remote_address.")])) { args in
            try connection.select(args["url"] as? String ?? "", server: server)
            return connection.state(server)
        }
        store.registerNativeTool(name: "copy_web_remote_address",
                                 description: "Copy a running web remote address to the Mac clipboard. Defaults to the first advertised address.",
                                 inputs: CommandField.structure([CommandField("url", "string", "An address from get_web_remote_address.", required: false)])) { args in
            let addresses = server.urls.map(\.absoluteString)
            guard let address = args["url"] as? String ?? addresses.first, addresses.contains(address) else {
                throw StudioError("The requested web remote address is unavailable.")
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(address, forType: .string)
            return ["url": address]
        }

        if serve {
            server.start { request in
                if request.path == "/api/client" {
                    return clients.handle(request, store: store)
                }
                return model.handle(request)
            }
        }
    }
}

struct WebRemoteMenu: View {
    let store: StudioStore

    var body: some View {
        Button("Web Remote…") {
            do { try store.perform("set_web_remote_connection_window", ["visible": true]) }
            catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
    }
}
#endif
