import SwiftUI
import WebKit

/// Web pages shown by web objects, like ProPresenter's Web fill. Each address loads once, at the object's size on
/// the 1920 × 1080 canvas, in a hidden browser window. Displays, previews, the editor and the broadcast all draw
/// the same snapshots, so every view shows the same moment of the page. A page closes a few seconds after nothing
/// shows it.
@MainActor
final class WebPages: ObservableObject {
    static let shared = WebPages()

    struct Key: Hashable {
        let url: URL
        let width: Int
        let height: Int
        let zoom: Double
        let refreshInterval: Double
    }

    private var pages: [Key: Page] = [:]
    private var cleanup: Timer?

    /// Accepts a full http or https address, or a bare host such as example.com, which gets https.
    static func address(_ text: String?) -> URL? {
        text.flatMap(WebAddress.normalized).flatMap(URL.init(string:))
    }

    /// The newest snapshot of a page, loading it if needed. Nil until the first snapshot is ready.
    func frame(for key: Key) -> CGImage? {
        let page = pages[key] ?? Page(key: key)
        pages[key] = page
        page.lastRequest = Date()
        scheduleCleanup()
        return page.latest
    }

    func status(for key: Key) -> (loading: Bool, title: String?, error: String?) {
        guard let page = pages[key] else { return (true, nil, nil) }
        return (page.loading, page.title, page.failure)
    }

    private func scheduleCleanup() {
        guard cleanup == nil else { return }
        cleanup = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for (key, page) in self.pages where Date().timeIntervalSince(page.lastRequest) > 3 {
                    page.close()
                    self.pages[key] = nil
                }
                if self.pages.isEmpty { self.cleanup?.invalidate(); self.cleanup = nil }
            }
        }
    }

    func register(in store: StudioStore) {
        let pageFields = CommandField.structure([
            CommandField("url", "string", "Address the page loaded."),
            CommandField("width", "integer", "Page width in pixels, the object's width on the 1920 × 1080 canvas."),
            CommandField("height", "integer", "Page height in pixels."),
            CommandField("zoom", "number", "Page zoom."),
            CommandField("refresh_seconds", "number", "Automatic reload interval for this instance in seconds. Zero disables automatic reload."),
            CommandField("loading", "boolean", "The page is still loading."),
            CommandField("title", "string", "The page's title once loaded.", required: false),
            CommandField("error", "string", "Why the page failed to load.", required: false)
        ])
        let list = CommandField.structure([CommandField("pages", "array", "Web pages currently shown by web objects.", items: pageFields)])
        let report = { [self] () -> JSONRecord in
            ["pages": pages.map { key, page in
                var entry: JSONRecord = ["url": key.url.absoluteString, "width": key.width, "height": key.height, "zoom": key.zoom,
                                         "refresh_seconds": key.refreshInterval, "loading": page.loading]
                entry["title"] = page.title
                entry["error"] = page.failure
                return entry
            }.sorted { ($0["url"] as? String ?? "") < ($1["url"] as? String ?? "") }]
        }
        store.registerNativeTool(name: "list_web_pages", description: "List the web pages that web objects are showing right now, with each page's loading state, title and any error. A page loads while a slide or editor shows its object.",
                                 inputs: CommandField.structure([]), outputSchema: list, readOnly: true) { _ in report() }
        store.registerNativeTool(name: "reload_web_page", description: "Reload every open web page at an address, like the Reload button in a web object's settings. Displays show the new page as soon as it loads.",
                                 inputs: CommandField.structure([CommandField("url", "string", "The web object's web_url.")]), outputSchema: list) { [self] args in
            guard let url = Self.address(args["url"] as? String) else { throw StudioError("Enter an http or https web address.") }
            let matching = pages.filter { $0.key.url == url }
            guard !matching.isEmpty else { throw StudioError("No web object is showing that page right now.") }
            matching.values.forEach { $0.reload() }
            return report()
        }
    }

    /// One loaded page in a hidden window, snapshotted about ten times a second while something shows it.
    private final class Page: NSObject, WKNavigationDelegate {
        let key: Key
        let webView: WKWebView
        var lastRequest = Date()
        private(set) var latest: CGImage?
        private(set) var loading = true
        var title: String? {
            guard let title = webView.title, !title.isEmpty else { return nil }
            return title
        }
        private(set) var failure: String?
        private var loadedAt = Date()
        private var snapshotting = false
        private var timer: Timer?
        #if os(macOS)
        private let window: NSWindow
        #else
        private let window: UIWindow
        #endif

        init(key: Key) {
            self.key = key
            let frame = CGRect(x: 0, y: 0, width: max(1, key.width), height: max(1, key.height))
            webView = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
            webView.pageZoom = key.zoom
            // The window keeps the page laid out and rendering; it sits off every screen.
            #if os(macOS)
            window = NSWindow(contentRect: frame.offsetBy(dx: -20_000, dy: -20_000), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.contentView = webView
            window.orderBack(nil)
            #else
            window = UIWindow(frame: frame.offsetBy(dx: -20_000, dy: 0))
            window.isUserInteractionEnabled = false
            window.addSubview(webView)
            window.isHidden = false
            #endif
            super.init()
            webView.navigationDelegate = self
            webView.load(URLRequest(url: key.url))
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }

        func reload() {
            loading = true
            failure = nil
            loadedAt = Date()
            webView.reload()
        }

        func close() {
            timer?.invalidate()
            webView.stopLoading()
            #if os(macOS)
            window.orderOut(nil)
            #else
            window.isHidden = true
            #endif
        }

        private func tick() {
            if key.refreshInterval > 0, !loading, Date().timeIntervalSince(loadedAt) >= key.refreshInterval { reload() }
            guard !snapshotting else { return }
            snapshotting = true
            webView.takeSnapshot(with: nil) { [weak self] image, _ in
                guard let self else { return }
                self.snapshotting = false
                #if os(macOS)
                if let image, let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { self.latest = picture }
                #else
                if let picture = image?.cgImage { self.latest = picture }
                #endif
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loading = false
            loadedAt = Date()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            loading = false
            failure = error.localizedDescription
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            loading = false
            failure = error.localizedDescription
        }
    }
}

/// A web object's picture: the shared page's newest snapshot, or a placeholder while it loads.
struct WebPicture: View {
    let address: String?
    /// The object's size on the 1920 × 1080 canvas, which is the size the page is laid out at.
    let canvasSize: CGSize
    let zoom: Double
    let refresh: Double
    @Environment(\.playsDeskMedia) private var play

    var body: some View {
        if let url = WebPages.address(address) {
            let key = WebPages.Key(url: url, width: Int(canvasSize.width.rounded()), height: Int(canvasSize.height.rounded()),
                                   zoom: zoom, refreshInterval: refresh)
            // Displays redraw ten times a second; the editor and thumbnails once a second.
            TimelineView(.periodic(from: .now, by: play ? 0.1 : 1)) { _ in
                if let frame = WebPages.shared.frame(for: key) {
                    Image(decorative: frame, scale: 1).resizable()
                } else {
                    ObjectPlaceholder(symbol: "globe", title: url.host ?? url.absoluteString)
                }
            }
        } else {
            ObjectPlaceholder(symbol: "globe", title: "Add a web address")
        }
    }
}
