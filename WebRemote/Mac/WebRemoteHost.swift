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
        store.registerNativeTool(name: "get_web_remote_address",
                                 description: "Read the browser remote’s current status and local network addresses.",
                                 inputs: CommandField.structure([]), readOnly: true) { _ in
            ["status": server.status, "urls": server.urls.map(\.absoluteString)]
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
    @ObservedObject private var server = WebRemoteServer.shared

    var body: some View {
        Menu("Web Remote") {
            if server.urls.isEmpty {
                Text(server.status)
            } else {
                ForEach(server.urls, id: \.self) { url in
                    Button("Copy " + url.absoluteString) {
                        do { try store.perform("copy_web_remote_address", ["url": url.absoluteString]) }
                        catch { ServiceFiles.shared.issue = error.localizedDescription }
                    }
                }
            }
        }
    }
}
#endif
