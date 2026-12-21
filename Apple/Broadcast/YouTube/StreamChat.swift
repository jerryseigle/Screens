import SwiftUI
import WebKit

/// The live stream's chat as YouTube shows it, with a box to answer in. Reading it this way uses none of YouTube's daily
/// allowance, however long the service is.
struct StreamChatView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var youTube = YouTubeLive.shared
    @ObservedObject private var choices = ScreenChoices.shared
    private var message: String { choices.field("broadcast", "chat_message") }

    var body: some View {
        if let broadcast = youTube.running?.broadcast, youTube.chatID != nil {
            VStack(spacing: 8) {
                YouTubeChatPage(broadcastID: broadcast.id)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                if broadcast.privacy == StreamDetails.Privacy.onlyYou.rawValue {
                    HStack {
                        Text("YouTube shows a private stream's chat only where you're signed in.").font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        Spacer()
                        Button("Open in browser") { _ = try? store.perform("open_youtube_page", ["page": "chat"]) }.buttonStyle(DeskControl())
                    }
                }
                HStack(spacing: 8) {
                    TextField("Write to the chat as \(youTube.account.channel?.title ?? "your channel")", text: Binding(get: { message }, set: type))
                        .textFieldStyle(.plain).deskField()
                        .onSubmit(send)
                    Button("Send", action: send).buttonStyle(DeskControl())
                        .disabled(youTube.sendingMessage || message.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !choices.notice("broadcast_chat").isEmpty {
                    Text(choices.notice("broadcast_chat")).font(Desk.font(size: 11)).foregroundStyle(Desk.live).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            DeskEmpty(icon: "bubble.left.and.bubble.right", title: "The chat opens here when a stream with chat starts.")
        }
    }

    private func type(_ text: String) { _ = try? store.perform("set_page_fields", ["page": "broadcast", "values": ["chat_message": text]]) }

    private func send() {
        let text = message
        guard !youTube.sendingMessage, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { @MainActor in
            do {
                _ = try await store.performAsync("send_stream_chat_message", ["text": text])
                if message == text { type("") }
                choices.report("broadcast_chat", "")
            } catch { choices.report("broadcast_chat", error.localizedDescription) }
        }
    }
}

/// YouTube's chat page. Links in it open in the browser, and it keeps nothing once it closes.
struct YouTubeChatPage {
    let broadcastID: String

    static func url(for id: String) -> URL { URL(string: "https://www.youtube.com/live_chat?is_popout=1&dark_theme=1&v=\(id)")! }

    static func openInBrowser(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var shown: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return .allow }
            if url.host == "www.youtube.com", url.path == "/live_chat" { return .allow }
            if action.navigationType == .linkActivated { YouTubeChatPage.openInBrowser(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, ["http", "https"].contains(url.scheme) { YouTubeChatPage.openInBrowser(url) }
            return nil
        }
    }

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    private func make(_ coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // YouTube turns away browsers it doesn't recognize, and a plain web view names none.
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        return view
    }

    @MainActor
    private func update(_ view: WKWebView, _ coordinator: Coordinator) {
        guard coordinator.shown != broadcastID else { return }
        coordinator.shown = broadcastID
        view.load(URLRequest(url: Self.url(for: broadcastID)))
    }
}

#if os(macOS)
extension YouTubeChatPage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context.coordinator) }
}
#else
extension YouTubeChatPage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context.coordinator) }
}
#endif

/// The chat in its own window, to keep beside the slides during a service.
struct StreamChatWindow: View {
    @ObservedObject var store: StudioStore
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        StreamChatView(store: store)
            .padding(12)
            .frame(minWidth: 300, minHeight: 360)
            .background(Desk.canvas)
            .preferredColorScheme(.dark)
            .onAppear {
                // The system opens the windows of last time again, and that stream is over.
                if YouTubeLive.shared.chatID == nil { close(); return }
                YouTubeLive.shared.closeChatWindow = close
                YouTubeLive.shared.chatWindowAppeared(true)
            }
            .onDisappear { YouTubeLive.shared.chatWindowAppeared(false) }
            #if os(iOS)
            .overlay(alignment: .topTrailing) {
                WindowCloseButton { store.dispatch("set_stream_chat_window", ["open": false]) { _ in } }.padding(14)
            }
            #endif
    }

    private func close() {
        #if os(iOS)
        AppWindows.dismiss("stream-chat")
        #else
        dismissWindow(id: "stream-chat")
        #endif
    }
}
