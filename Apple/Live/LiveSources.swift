import AVFoundation
import Combine
import SwiftUI
#if os(macOS)
import ScreenCaptureKit
#endif

/// Live pictures from outside Screens: NDI sources on the network and other apps' windows (a Zoom call, a
/// browser, a countdown app), alongside the cameras in VideoInputs. Each source runs once and every display,
/// preview, NDI and SDI output and the broadcast draw its newest frame.
@MainActor
final class LiveSources: ObservableObject {
    static let shared = LiveSources()

    @Published private(set) var ndiSources: [String] = []
    @Published private(set) var windows: [WindowSource] = []
    @Published private(set) var screenAccess = "unknown"
    private var receivers: [String: NDIRuntime.Receiver] = [:]
    private var cleanup: Timer?
    #if os(macOS)
    private var captures: [String: WindowCapture] = [:]
    #endif

    struct WindowSource: Identifiable, Equatable {
        /// bundle|title, which survives the window being closed and opened again.
        let id: String
        let app: String
        let title: String
        var record: JSONRecord { ["source_id": "window:" + id, "app": app, "title": title, "kind": "window"] }
    }

    func register(in store: StudioStore) {
        store.registerNativeAsyncTool(name: "list_live_sources", description: "List live pictures that can be a background or fill an object: cameras and capture cards, NDI sources on the network, and other apps' windows. Use a source_id with play_live_background, or as video_input_id on a live video object or fill.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                        CommandField("sources", "array", "Sources with source_id, kind and name.", items: ["type": "object"]),
                                        CommandField("ndi_available", "boolean", "The NDI runtime is installed."),
                                        CommandField("screen_recording", "string", "Whether macOS allows Screens to show other apps' windows: granted or denied."),
                                        CommandField("notes", "array", "What is needed for missing kinds of source.", items: ["type": "string"])
                                      ]), readOnly: true) { [self] _ in
            await refresh()
            var sources: [JSONRecord] = VideoInputs.shared.devices.map { ["source_id": $0.id, "kind": "camera", "name": $0.name] }
            sources += ndiSources.map { ["source_id": "ndi:" + $0, "kind": "ndi", "name": $0] }
            sources += windows.map(\.record)
            var notes: [String] = []
            if !NDIRuntime.shared.available { notes.append("Install the free NDI Tools from ndi.video to use NDI sources and outputs.") }
            #if os(macOS)
            if screenAccess != "granted" { notes.append("Allow Screens under Screen & System Audio Recording in System Settings to show other apps' windows. request_screen_recording_access asks macOS.") }
            #else
            notes.append("iPadOS doesn't let apps show other apps' windows, so window sources are on Mac only.")
            #endif
            return ["sources": sources, "ndi_available": NDIRuntime.shared.available, "screen_recording": screenAccess, "notes": notes]
        }
        store.registerNativeAsyncTool(name: "request_screen_recording_access", description: "Ask macOS to let Screens show other apps' windows. The operator decides in the macOS prompt, or in System Settings, which opens once macOS has already asked. Screens must be opened again afterward.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("screen_recording", "string", "granted or denied.")])) { [self] _ in
            #if os(macOS)
            await Permissions.shared.request(.screenRecording)
            screenAccess = CGPreflightScreenCaptureAccess() ? "granted" : "denied"
            #else
            screenAccess = "denied"
            throw StudioError("iPadOS doesn't let apps show other apps' windows, so there is nothing to allow.")
            #endif
            return ["screen_recording": screenAccess]
        }
    }

    func refresh() async {
        let runtime = NDIRuntime.shared
        ndiSources = await Task.detached { runtime.available ? runtime.sources() : [] }.value
        #if os(macOS)
        screenAccess = CGPreflightScreenCaptureAccess() ? "granted" : "denied"
        guard screenAccess == "granted", let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { windows = []; return }
        let own = Bundle.main.bundleIdentifier
        windows = content.windows.compactMap { window in
            guard let app = window.owningApplication, app.bundleIdentifier != own, let title = window.title, !title.isEmpty,
                  window.frame.width > 80, window.frame.height > 60, window.windowLayer == 0 else { return nil }
            return WindowSource(id: app.bundleIdentifier + "|" + title, app: app.applicationName, title: title)
        }
        #endif
    }

    /// The newest frame of an NDI source or window, starting it if needed. Nil until the first frame arrives.
    func frame(for fillID: String) -> CGImage? {
        scheduleCleanup()
        guard let source = LiveSourceRef.parse(fillID) else { return nil }
        switch source.kind {
        case .ndi:
            if receivers[source.id] == nil { receivers[source.id] = NDIRuntime.Receiver(name: source.id) }
            return receivers[source.id]?.frame
        case .window:
            #if os(macOS)
            if captures[source.id] == nil { captures[source.id] = WindowCapture(key: source.id) }
            return captures[source.id]?.frame
            #else
            // iPadOS lets no app show another app's windows.
            return nil
            #endif
        case .camera:
            return VideoInputs.shared.frame(for: source.id)
        }
    }

    func isConnected(_ fillID: String) -> Bool {
        guard let source = LiveSourceRef.parse(fillID) else { return VideoInputs.shared.isConnected(fillID) }
        switch source.kind {
        case .ndi: return ndiSources.contains(source.id) || receivers[source.id]?.frame != nil
        case .window: return windows.contains { $0.id == source.id }
        case .camera: return VideoInputs.shared.isConnected(source.id)
        }
    }

    /// Sources nothing has drawn for a few seconds stop, so a closed slide never keeps a camera or stream open.
    private func scheduleCleanup() {
        guard cleanup == nil else { return }
        cleanup = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for (name, receiver) in self.receivers where Date().timeIntervalSince(receiver.lastRequest) > 5 { receiver.stop(); self.receivers[name] = nil }
                #if os(macOS)
                for (key, capture) in self.captures where Date().timeIntervalSince(capture.lastRequest) > 5 { capture.stop(); self.captures[key] = nil }
                #endif
            }
        }
    }
}

#if os(macOS)
/// One app window captured with ScreenCaptureKit at up to 30 frames a second.
final class WindowCapture: NSObject, SCStreamOutput, @unchecked Sendable {
    private let key: String
    private var stream: SCStream?
    private let lock = NSLock()
    private var latest: CGImage?
    private var requested = Date()
    private let context = CIContext()

    var lastRequest: Date { lock.lock(); defer { lock.unlock() }; return requested }
    var frame: CGImage? { lock.lock(); defer { lock.unlock() }; requested = Date(); return latest }

    init(key: String) {
        self.key = key
        super.init()
        Task { await start() }
    }

    private func start() async {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              let window = content.windows.first(where: { $0.owningApplication?.bundleIdentifier == parts[0] && $0.title == parts[1] })
                ?? content.windows.first(where: { $0.owningApplication?.bundleIdentifier == parts[0] && ($0.title ?? "").hasPrefix(parts[1].prefix(12)) }) else { return }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(window.frame.width * 2)
        configuration.height = Int(window.frame.height * 2)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration, delegate: nil)
        try? stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .global(qos: .userInitiated))
        try? await stream.startCapture()
        lock.lock(); self.stream = stream; lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sampleBuffer.imageBuffer,
              let image = context.createCGImage(CIImage(cvPixelBuffer: buffer), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))) else { return }
        lock.lock(); latest = image; lock.unlock()
    }

    func stop() {
        lock.lock(); let current = stream; stream = nil; lock.unlock()
        Task { try? await current?.stopCapture() }
    }
}
#endif

private struct LiveBackdropKey: EnvironmentKey { static let defaultValue: LiveSourceRef? = nil }
extension EnvironmentValues {
    /// A live source playing on the Video layer, drawn by SlideCanvas in place of a file or design.
    var liveBackdrop: LiveSourceRef? {
        get { self[LiveBackdropKey.self] }
        set { self[LiveBackdropKey.self] = newValue }
    }
}

/// A live source's newest frame, refreshed up to 30 times a second.
struct LiveSourcePicture: View {
    let source: LiveSourceRef
    var scaling = MediaScaling.fill
    @Environment(\.showsThisMac) private var here
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        if !here, other.isRunning {
            OtherMacPicture(input: other.videoInput(showing: source), name: source.name, scaling: source.fit == true ? .fit : scaling, mirrored: source.mirrored == true)
        } else {
            picture
        }
    }

    private var picture: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            if let frame = source.kind == .camera ? VideoInputs.shared.frame(for: source.id) : LiveSources.shared.frame(for: source.fillID) {
                MediaPicture(image: Image(decorative: frame, scale: 1), scaling: source.fit == true ? .fit : scaling)
                    .scaleEffect(x: source.mirrored == true ? -1 : 1, y: 1)
            } else {
                ZStack {
                    Color.black
                    VStack(spacing: 6) {
                        Image(systemName: source.kind == .ndi ? "antenna.radiowaves.left.and.right" : source.kind == .window ? "macwindow" : "video")
                            .font(.system(size: 28, weight: .light))
                        Text("Waiting for " + source.name).font(.caption)
                    }.foregroundStyle(.white.opacity(0.5))
                }
            }
        }
    }
}

/// Sends displays to the network as NDI sources, each named after Screens and the display, from the same
/// picture the display shows. With alpha the words key straight into vMix, OBS or a switcher.
@MainActor
final class NDIOutputs {
    static let shared = NDIOutputs()
    private struct Running {
        let sender: NDIRuntime.Sender
        let capture: FeedCapture
        let settings: NDIOutputSettings
        var task: Task<Void, Never>?
    }
    private var running: [String: Running] = [:]
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeTool(name: "get_ndi_status", description: "Read which displays are sent over NDI, their source names, how many receivers are watching each, and whether the NDI runtime is installed.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("available", "boolean", "The NDI runtime is installed."),
                                    CommandField("runtime", "string", "Where it was found.", required: false),
                                    CommandField("outputs", "array", "NDI outputs.", items: ["type": "object"])
                                 ]), readOnly: true) { [self] _ in
            var result: JSONRecord = ["available": NDIRuntime.shared.available,
                                      "outputs": running.map { ["output_id": $0.key, "name": "Screens " + $0.value.settings.name, "alpha": $0.value.settings.alpha, "receivers": $0.value.sender.connections] }]
            result["runtime"] = NDIRuntime.shared.location
            return result
        }
    }

    /// Starts and stops senders to match each display's NDI settings.
    func apply(_ setup: ShowSetup) {
        let wanted = setup.outputSettings.filter { $0.value.ndi.enabled }
        for (id, entry) in running where wanted[id]?.ndi != entry.settings {
            entry.task?.cancel()
            running[id] = nil
        }
        NDIAudioFeed.shared.set(running.values.map(\.sender))
        guard NDIRuntime.shared.available else { return }
        for (id, settings) in wanted where running[id] == nil {
            guard let sender = NDIRuntime.Sender(name: "Screens " + (settings.ndi.name.isEmpty ? id : settings.ndi.name)),
                  let capture = try? FeedCapture(size: .fullHD, keyed: settings.ndi.alpha) else { continue }
            var entry = Running(sender: sender, capture: capture, settings: settings.ndi)
            let fps = max(10, min(60, settings.ndi.framesPerSecond))
            entry.task = Task { [weak self] in
                while !Task.isCancelled {
                    let started = Date()
                    if let self, let output = self.store?.ownOutputs.first(where: { $0.id == id }), let frame = capture.image(for: output) {
                        sender.send(frame, alpha: settings.ndi.alpha, fps: fps)
                    }
                    let wait = max(0.001, 1.0 / Double(fps) - Date().timeIntervalSince(started))
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
            running[id] = entry
        }
        NDIAudioFeed.shared.set(running.values.map(\.sender))
    }
}
