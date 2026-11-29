#if os(macOS)
import AppKit
import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

@MainActor
final class WebRemoteConnectionWindow: ObservableObject {
    @Published private var preferredURL: URL?
    private var window: NSWindow?

    func addresses(_ server: WebRemoteServer) -> [URL] {
        server.urls.filter { url in
            guard let host = url.host else { return false }
            let literal = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            return IPv4Address(literal) != nil || IPv6Address(literal) != nil
        }
    }

    func address(_ server: WebRemoteServer) -> URL? {
        let choices = addresses(server)
        if let preferredURL, choices.contains(preferredURL) { return preferredURL }
        return choices.first
    }

    func state(_ server: WebRemoteServer) -> JSONRecord {
        let url = address(server)
        return ["status": server.status, "urls": server.urls.map(\.absoluteString),
                "window_visible": window?.isVisible == true,
                "qr_url": url?.absoluteString as Any? ?? NSNull(),
                "ip_urls": addresses(server).map(\.absoluteString)]
    }

    func select(_ url: String, server: WebRemoteServer) throws {
        guard let match = addresses(server).first(where: { $0.absoluteString == url }) else {
            throw StudioError("Choose a current network address from get_web_remote_address.")
        }
        preferredURL = match
    }

    func show(_ visible: Bool, store: StudioStore, server: WebRemoteServer) {
        guard visible else { window?.close(); return }
        if window == nil {
            let view = WebRemoteConnectionView(connection: self, server: server, store: store)
            let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
            panel.styleMask = [.titled, .closable]
            panel.title = "Web Remote"
            panel.setAccessibilityIdentifier("web-remote-connection")
            panel.isReleasedWhenClosed = false
            if let host = NSApp.keyWindow {
                let center = NSPoint(x: host.frame.midX, y: host.frame.midY)
                panel.setFrameOrigin(NSPoint(x: center.x - panel.frame.width / 2, y: center.y - panel.frame.height / 2))
            } else {
                panel.center()
            }
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct WebRemoteConnectionView: View {
    @ObservedObject var connection: WebRemoteConnectionWindow
    @ObservedObject var server: WebRemoteServer
    let store: StudioStore

    var body: some View {
        VStack(spacing: 18) {
            Text("Connect to Screens").font(.title.bold())
            Text("Join the same network as this Mac, then scan the code with your phone or tablet.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let url = connection.address(server) {
                RemoteQRCode(url: url)
                VStack(spacing: 10) {
                    Text(url.absoluteString)
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Web remote address, " + url.absoluteString)
                    HStack {
                        Button {
                            run("copy_web_remote_address", ["url": url.absoluteString])
                        } label: { Label("Copy Address", systemImage: "doc.on.doc") }
                        let addresses = connection.addresses(server)
                        if addresses.count > 1 {
                            Menu("Network Address") {
                                ForEach(addresses, id: \.self) { address in
                                    Button {
                                        run("set_web_remote_connection_address", ["url": address.absoluteString])
                                    } label: {
                                        if address == url { Label(address.absoluteString, systemImage: "checkmark") }
                                        else { Text(address.absoluteString) }
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
            } else {
                ContentUnavailableView("Waiting for a network address", systemImage: "network.slash",
                                       description: Text(server.status == "Ready" ? "Connect this Mac to Wi-Fi or Ethernet." : server.status))
                    .frame(height: 248)
            }
        }
        .padding(28).frame(width: 430)
    }

    private func run(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

private struct RemoteQRCode: View {
    let url: URL
    private static let context = CIContext()

    var body: some View {
        if let pattern = Self.image(for: url) {
            // Integer module sizes and a white quiet zone keep the code legible at every display scale.
            let pointsPerModule = max(1, 248 / (pattern.width + 8))
            Image(decorative: pattern, scale: 1)
                .interpolation(.none).resizable()
                .frame(width: CGFloat(pattern.width * pointsPerModule), height: CGFloat(pattern.height * pointsPerModule))
                .padding(CGFloat(4 * pointsPerModule)).background(.white, in: RoundedRectangle(cornerRadius: 10))
                .frame(height: 248)
                .accessibilityElement(children: .ignore).accessibilityLabel("QR code for " + url.absoluteString)
        } else {
            Text("Use the address below to connect.").foregroundStyle(.secondary)
        }
    }

    static func image(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        return context.createCGImage(code, from: code.extent)
    }
}
#endif
