#if os(macOS)
import AppKit
#else
import UIKit
#endif
import WebKit

/// One end of a live video connection between two computers, using the WebRTC that comes with macOS and iPadOS. A web view off screen
/// holds the connection; Screens hands it pictures to send, or asks it for the newest picture received. The video goes
/// straight from one Mac to the other. Nothing on the web is loaded.
///
/// Screens drives both ends from its own timers, because macOS slows down the timers of a page nobody sees.
@MainActor
final class LiveVideoLink: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    enum Event {
        /// For the other Mac: what this one offers or accepts, and the ways to reach it.
        case signal(JSONRecord)
        case state(String)
        case picture(CGImage)
    }

    private let web: WKWebView
    #if os(macOS)
    private let window: NSWindow
    #endif
    private var waiting: [(String, JSONRecord)] = []
    private var ready = false
    var on: ((Event) -> Void)?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        // Without this, two Macs in one building can't find each other by their address there and may take a longer way.
        if configuration.preferences.responds(to: NSSelectorFromString("_setICECandidateFilteringEnabled:")) {
            configuration.preferences.setValue(false, forKey: "ICECandidateFilteringEnabled")
        }
        let size = CGRect(x: 0, y: 0, width: 320, height: 180)
        web = WKWebView(frame: size, configuration: configuration)
        #if os(macOS)
        // Far off every screen: a page in no window, or in a hidden one, stops drawing.
        window = NSWindow(contentRect: size.offsetBy(dx: -20_000, dy: -20_000), styleMask: .borderless, backing: .buffered, defer: false)
        #endif
        super.init()
        configuration.userContentController.add(self, name: "screens")
        web.navigationDelegate = self
        #if os(macOS)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]
        window.contentView = web
        window.orderBack(nil)
        #else
        HiddenWebHost.attach(web)
        #endif
        // WebRTC needs a secure address for the page. This names one without loading it.
        web.loadHTMLString(Self.page, baseURL: URL(string: "https://app.churchpolished.com/"))
    }

    /// Ends the connection. A web view's handler keeps its owner alive, so this has to be called.
    func close() {
        on = nil
        web.evaluateJavaScript("if (pc) pc.close()") { _, _ in }
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        #if os(macOS)
        window.contentView = nil
        window.close()
        #else
        web.removeFromSuperview()
        #endif
    }

    // MARK: Connecting

    /// Starts sending, at most `kbps`, to whoever answers.
    func offer(servers: [JSONRecord], size: CGSize, kbps: Int) {
        call("await offer(servers, width, height, limit)", ["servers": servers, "width": size.width, "height": size.height, "limit": kbps * 1000])
    }

    /// Gets ready to receive.
    func prepare(servers: [JSONRecord]) { call("make(servers)", ["servers": servers]) }

    /// Takes in what the other Mac offered, accepted, or where it can be reached.
    func take(_ signal: JSONRecord) {
        if let sdp = signal["sdp"] as? String { call("await remote(type, sdp)", ["type": signal["type"] as? String ?? "offer", "sdp": sdp]) }
        else if let candidate = signal["candidate"] as? String { call("await reach(candidate)", ["candidate": candidate]) }
    }

    // MARK: Pictures

    func send(_ jpeg: Data) { if ready { call("await frame(data)", ["data": jpeg.base64EncodedString()]) } }

    /// Asks for the newest picture received, which arrives as an event when there is a new one.
    func requestPicture() { if ready { call("grab()") } }

    /// Whether Cloudflare is carrying the video between the Macs, because a network blocked the direct way.
    func isCarried() async -> Bool {
        await withCheckedContinuation { done in
            web.callAsyncJavaScript("return await carried()", arguments: [:], in: nil, in: .page) { done.resume(returning: (try? $0.get()) as? Bool ?? false) }
        }
    }

    private func call(_ script: String, _ arguments: JSONRecord = [:]) {
        guard ready else { waiting.append((script, arguments)); return }
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        let calls = waiting
        waiting = []
        for (script, arguments) in calls { call(script, arguments) }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? JSONRecord else { return }
        switch body["kind"] as? String {
        case "signal": if let signal = body["signal"] as? JSONRecord { on?(.signal(signal)) }
        case "state": on?(.state(body["state"] as? String ?? ""))
        case "picture":
            guard let text = (body["data"] as? String)?.split(separator: ",").last, let data = Data(base64Encoded: String(text)),
                  let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            on?(.picture(image))
        default: break
        }
    }

    private static let page = """
    <!doctype html><canvas id=sending></canvas><video id=received muted playsinline autoplay></video>
    <script>
    const post = (message) => webkit.messageHandlers.screens.postMessage(message);
    let pc, stream, sender, described = false, early = [], shown = -1;
    const drawn = document.createElement('canvas');
    function make(servers) {
      pc = new RTCPeerConnection({ iceServers: servers });
      pc.onicecandidate = (event) => { if (event.candidate) post({ kind: 'signal', signal: { candidate: JSON.stringify(event.candidate) } }); };
      pc.onconnectionstatechange = () => post({ kind: 'state', state: pc.connectionState });
      pc.ontrack = (event) => { received.srcObject = event.streams[0] || new MediaStream([event.track]); received.play(); };
    }
    async function offer(servers, width, height, limit) {
      make(servers);
      sending.width = width; sending.height = height;
      sending.getContext('2d').fillRect(0, 0, width, height);
      stream = sending.captureStream(0);
      const track = stream.getVideoTracks()[0];
      track.contentHint = 'detail';
      sender = pc.addTrack(track, stream);
      await pc.setLocalDescription(await pc.createOffer());
      const settings = sender.getParameters();
      if (settings.encodings && settings.encodings[0]) { settings.encodings[0].maxBitrate = limit; await sender.setParameters(settings).catch(() => {}); }
      post({ kind: 'signal', signal: { type: 'offer', sdp: pc.localDescription.sdp } });
    }
    async function remote(type, sdp) {
      if (!pc) return;
      await pc.setRemoteDescription({ type, sdp });
      described = true;
      for (const candidate of early.splice(0)) await reach(candidate);
      if (type !== 'offer') return;
      await pc.setLocalDescription(await pc.createAnswer());
      post({ kind: 'signal', signal: { type: 'answer', sdp: pc.localDescription.sdp } });
    }
    async function reach(candidate) {
      if (!pc || !described) { early.push(candidate); return; }
      await pc.addIceCandidate(JSON.parse(candidate)).catch(() => {});
    }
    async function frame(data) {
      if (!stream) return;
      const picture = new Image();
      picture.src = 'data:image/jpeg;base64,' + data;
      await picture.decode();
      sending.getContext('2d').drawImage(picture, 0, 0, sending.width, sending.height);
      const track = stream.getVideoTracks()[0];
      if (track.requestFrame) track.requestFrame(); else if (stream.requestFrame) stream.requestFrame();
    }
    function grab() {
      if (!received.videoWidth || received.currentTime === shown) return;
      shown = received.currentTime;
      drawn.width = received.videoWidth; drawn.height = received.videoHeight;
      drawn.getContext('2d').drawImage(received, 0, 0);
      post({ kind: 'picture', data: drawn.toDataURL('image/jpeg', 0.8) });
    }
    async function carried() {
      if (!pc) return false;
      const all = new Map();
      (await pc.getStats()).forEach((entry) => all.set(entry.id, entry));
      for (const pair of all.values()) {
        if (pair.type !== 'candidate-pair' || pair.state !== 'succeeded' || !pair.nominated) continue;
        if ([pair.localCandidateId, pair.remoteCandidateId].some((id) => all.get(id)?.candidateType === 'relay')) return true;
      }
      return false;
    }
    </script>
    """
}

#if os(iOS)
/// iPadOS runs a web page only while it is in a window, so the hidden pages Screens uses (live video links and web
/// pages on displays) sit behind everything in the operator's window, too faint to see and never touched.
@MainActor
enum HiddenWebHost {
    static func attach(_ web: WKWebView) {
        web.alpha = 0.011
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        guard let window = OperatorInterface.activeWindow ?? UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else {
            // Before the window is up, try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if web.superview == nil { attach(web) } }
            return
        }
        window.insertSubview(web, at: 0)
    }
}
#endif
