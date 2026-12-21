import AVFoundation
import CoreImage
import SwiftUI

/// Cameras and capture cards that the Video layer and live video objects show, like ProPresenter's video inputs.
/// Each device runs one capture session shared by every display, preview and the broadcast,
/// and stops a few seconds after nothing shows it. The editor shows a placeholder instead of starting a camera.
@MainActor
final class VideoInputs: NSObject, ObservableObject {
    static let shared = VideoInputs()

    struct Device: Identifiable, Equatable {
        let id: String
        let name: String
        /// built_in, external, continuity or other.
        let kind: String
        var symbol: String { kind == "external" ? "video.fill" : "web.camera" }
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var access = "not_determined"

    private var feeds: [String: Feed] = [:]
    private var cleanup: Timer?
    private var observers: [NSObjectProtocol] = []

    /// The camera system starts only when something asks for inputs, so launching Screens
    /// or listing its commands never wakes a camera driver.
    private override init() {
        super.init()
    }

    /// The operator's camera permission: authorized, denied, restricted or not_determined.
    static func currentAccess() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        default: "not_determined"
        }
    }

    func refresh() {
        if observers.isEmpty {
            for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                })
            }
        }
        access = Self.currentAccess()
        #if os(macOS)
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera]
        #else
        // The iPad's own cameras, and a camera or capture card on its USB-C port.
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .external]
        #endif
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        devices = found.map { device in
            #if os(macOS)
            let kind: String = switch device.deviceType {
            case .builtInWideAngleCamera: "built_in"
            case .external: "external"
            case .continuityCamera: "continuity"
            default: "other"
            }
            #else
            let kind: String = switch device.deviceType {
            case .builtInWideAngleCamera, .builtInUltraWideCamera: "built_in"
            case .external: "external"
            default: "other"
            }
            #endif
            return Device(id: device.uniqueID, name: device.localizedName, kind: kind)
        }
    }

    /// Whether a camera is connected. An empty ID asks about any camera.
    func isConnected(_ id: String?) -> Bool {
        if observers.isEmpty { refresh() }
        guard let id, !id.isEmpty else { return !devices.isEmpty }
        // NDI sources and app windows are live inputs too.
        if LiveSourceRef.parse(id) != nil { return LiveSources.shared.isConnected(id) }
        return devices.contains { $0.id == id }
    }

    /// The name an object's input shows in the editor. An empty ID follows the system's default camera.
    func name(for id: String?) -> String {
        guard let id, !id.isEmpty else { return "Default camera" }
        if let source = LiveSourceRef.parse(id) { return source.kind == .ndi ? "NDI: " + source.name : "Window: " + (source.name.split(separator: "|").last.map(String.init) ?? source.name) }
        if observers.isEmpty { refresh() }
        return devices.first { $0.id == id }?.name ?? "Disconnected input"
    }

    /// The latest frame from a device, starting its capture session if needed. Nil until the first frame arrives,
    /// and always nil without camera permission.
    func frame(for id: String?) -> CGImage? {
        if let id, LiveSourceRef.parse(id) != nil { return LiveSources.shared.frame(for: id) }
        if observers.isEmpty { refresh() }
        guard access == "authorized" else { return nil }
        let device: AVCaptureDevice? = if let id, !id.isEmpty { AVCaptureDevice(uniqueID: id) } else { AVCaptureDevice.default(for: .video) }
        guard let device else { return nil }
        let feed = feeds[device.uniqueID] ?? Feed(device: device)
        feeds[device.uniqueID] = feed
        feed.lastRequest = Date()
        scheduleCleanup()
        return feed.latest
    }

    private func scheduleCleanup() {
        guard cleanup == nil else { return }
        cleanup = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for (id, feed) in self.feeds where Date().timeIntervalSince(feed.lastRequest) > 3 {
                    feed.stop()
                    self.feeds[id] = nil
                }
                if self.feeds.isEmpty { self.cleanup?.invalidate(); self.cleanup = nil }
            }
        }
    }

    func register(in store: StudioStore) {
        VideoInputNames.resolve = { id in
            MainActor.assumeIsolated {
                let name = VideoInputs.shared.name(for: id)
                return name == "Disconnected input" ? nil : name
            }
        }
        let deviceFields = CommandField.structure([
            CommandField("id", "string", "Input ID to use as video_input_id."),
            CommandField("name", "string", "Name the system gives the camera or capture device."),
            CommandField("kind", "string", "Where the input comes from.", choices: ["built_in", "external", "continuity", "other"]),
            CommandField("default", "boolean", "The system's default camera, shown when video_input_id is empty.")
        ])
        let state = CommandField.structure([
            CommandField("access", "string", "The operator's camera permission. Live video shows only when it is authorized.",
                         choices: ["authorized", "denied", "restricted", "not_determined"]),
            CommandField("inputs", "array", "Connected cameras and capture devices.", items: deviceFields)
        ])
        let report = { [self] () -> JSONRecord in
            refresh()
            let fallback = AVCaptureDevice.default(for: .video)?.uniqueID
            return ["access": access, "inputs": devices.map { ["id": $0.id, "name": $0.name, "kind": $0.kind, "default": $0.id == fallback] }]
        }
        store.registerNativeTool(name: "list_video_inputs", description: "List the cameras and capture devices a live video object can show, and the operator's camera permission. Place one with insert_slide_object or add_theme_element using kind video_input and video_input_id.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in report() }
        store.registerNativeAsyncTool(name: "request_video_input_access", description: "Ask the operator for camera permission so live video objects can show their inputs. The system shows its own prompt the first time; the operator decides. Afterward the choice can only be changed in System Settings, Privacy & Security, Camera.",
                                      inputs: CommandField.structure([]), outputSchema: state) { _ in
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            return report()
        }
    }

    /// One device's capture session. Frames arrive on a background queue and the newest is kept for drawing.
    private final class Feed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "screens.video-input")
        private let context = CIContext(options: [.cacheIntermediates: false])
        private let lock = NSLock()
        private var newest: CGImage?
        var lastRequest = Date()

        var latest: CGImage? {
            lock.lock(); defer { lock.unlock() }
            return newest
        }

        init(device: AVCaptureDevice) {
            super.init()
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            queue.async { [session] in session.startRunning() }
        }

        func stop() {
            queue.async { [session] in session.stopRunning() }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let image = CIImage(cvPixelBuffer: buffer)
            guard let frame = context.createCGImage(image, from: image.extent) else { return }
            lock.lock()
            newest = frame
            lock.unlock()
        }
    }
}

/// A live video object's picture. Displays, previews and the broadcast show the input; the editor and thumbnails
/// show a labeled placeholder, so opening the editor never turns on a camera.
struct VideoInputPicture: View {
    let inputID: String?
    let scaling: MediaScaling
    let mirrored: Bool
    @Environment(\.playsDeskMedia) private var play
    @Environment(\.capturesDeskMedia) private var capture
    @Environment(\.showsThisMac) private var here
    @ObservedObject private var inputs = VideoInputs.shared
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        if play, !here, let report = other.report {
            OtherMacPicture(input: report.videoInputs.first { $0.source.fillID == inputID }, name: "Live video", scaling: scaling, mirrored: mirrored)
        } else if play && !capture {
            TimelineView(.periodic(from: .now, by: 1 / 30)) { _ in live }
        } else if capture {
            live
        } else {
            placeholder
        }
    }

    @ViewBuilder private var live: some View {
        if let frame = inputs.frame(for: inputID) {
            MediaPicture(image: Image(decorative: frame, scale: 1), scaling: scaling)
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        } else {
            Color.black
        }
    }

    private var placeholder: some View {
        ObjectPlaceholder(symbol: "video.fill", title: inputs.name(for: inputID))
    }
}

/// The striped stand-in the editor shows for content that appears only on displays, such as live video,
/// or for a web page that has not loaded yet.
struct ObjectPlaceholder: View {
    let symbol: String
    let title: String

    var body: some View {
        GeometryReader { box in
            ZStack {
                Color(white: 0.1)
                Path { path in
                    let step: CGFloat = 14
                    var offset: CGFloat = -box.size.height
                    while offset < box.size.width {
                        path.move(to: CGPoint(x: offset, y: box.size.height))
                        path.addLine(to: CGPoint(x: offset + box.size.height, y: 0))
                        offset += step
                    }
                }
                .stroke(Color.yellow.opacity(0.22), lineWidth: 1.5)
                VStack(spacing: 4) {
                    Image(systemName: symbol).font(.system(size: max(10, min(box.size.width, box.size.height) * 0.16)))
                    if min(box.size.width, box.size.height) > 60 {
                        Text(title).font(.system(size: max(9, box.size.height * 0.07), weight: .semibold)).lineLimit(1)
                    }
                }
                .foregroundStyle(.white.opacity(0.75)).padding(6)
            }
            .clipped()
        }
    }
}
