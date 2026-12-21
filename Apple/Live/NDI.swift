import CoreGraphics
import CoreVideo
import Foundation
import Darwin

/// NDI in and out, through the shared NDI runtime that NDI's free tools install (ndi.video). Screens loads it
/// when first needed and works without it; list_live_sources and the output settings say when it is missing.
/// The structures below are laid out exactly as the published NDI headers describe them for 64-bit Macs.
final class NDIRuntime: @unchecked Sendable {
    static let shared = NDIRuntime()

    private typealias Initialize = @convention(c) () -> Bool
    private typealias FindCreate = @convention(c) (UnsafeRawPointer?) -> OpaquePointer?
    private typealias FindWait = @convention(c) (OpaquePointer?, UInt32) -> Bool
    private typealias FindSources = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UInt32>) -> UnsafeRawPointer?
    private typealias RecvCreate = @convention(c) (UnsafeRawPointer?) -> OpaquePointer?
    private typealias RecvCapture = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32) -> Int32
    private typealias RecvFreeVideo = @convention(c) (OpaquePointer?, UnsafeRawPointer?) -> Void
    private typealias Destroy = @convention(c) (OpaquePointer?) -> Void
    private typealias SendCreate = @convention(c) (UnsafeRawPointer?) -> OpaquePointer?
    private typealias SendVideo = @convention(c) (OpaquePointer?, UnsafeRawPointer?) -> Void
    private typealias SendConnections = @convention(c) (OpaquePointer?, UInt32) -> Int32
    private typealias SendAudio = @convention(c) (OpaquePointer?, UnsafeRawPointer?) -> Void

    private var findCreate: FindCreate?
    private var findWait: FindWait?
    private var findSources: FindSources?
    private var findDestroy: Destroy?
    private var recvCreate: RecvCreate?
    private var recvCapture: RecvCapture?
    private var recvFreeVideo: RecvFreeVideo?
    private var recvDestroy: Destroy?
    private var sendCreate: SendCreate?
    private var sendVideo: SendVideo?
    private var sendConnections: SendConnections?
    private var sendAudio: SendAudio?
    private var sendDestroy: Destroy?
    private(set) var location: String?
    private var finder: OpaquePointer?
    private let lock = NSLock()

    static let searchPaths: [String] = {
        // The copy built into Screens comes first, so a church needs no separate install.
        var paths: [String] = [Bundle.main.privateFrameworksPath.map { $0 + "/libndi.dylib" }].compactMap { $0 }
        for variable in ["NDI_RUNTIME_DIR_V6", "NDI_RUNTIME_DIR_V5"] {
            if let folder = ProcessInfo.processInfo.environment[variable] { paths.append(folder + "/libndi.dylib") }
        }
        return paths + ["/usr/local/lib/libndi.dylib", "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
                        "/Library/Application Support/NewTek/NDI/libndi.dylib", "/Library/NDI/libndi.dylib", "/opt/homebrew/lib/libndi.dylib"]
    }()

    #if os(iOS)
    /// iPadOS lets an app run only code built into it, so the NDI library is linked into Screens itself when the NDI
    /// SDK is in Vendor/NDI at build time (Config/Screens.xcconfig).
    private static let builtIn = UnsafeMutableRawPointer(bitPattern: -2)

    lazy var available: Bool = {
        // NDI's iPadOS library hides its functions, so Apple/Live/NDILinked.c, linked with them, returns each by name.
        typealias Lookup = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
        guard let lookup = dlsym(Self.builtIn, "screens_ndi_function").map({ unsafeBitCast($0, to: Lookup.self) }) else { return false }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? { name.withCString { lookup($0) }.map { unsafeBitCast($0, to: type) } }
        guard let initialize = symbol("NDIlib_initialize", Initialize.self), initialize() else { return false }
        findCreate = symbol("NDIlib_find_create_v2", FindCreate.self)
        findWait = symbol("NDIlib_find_wait_for_sources", FindWait.self)
        findSources = symbol("NDIlib_find_get_current_sources", FindSources.self)
        findDestroy = symbol("NDIlib_find_destroy", Destroy.self)
        recvCreate = symbol("NDIlib_recv_create_v3", RecvCreate.self)
        recvCapture = symbol("NDIlib_recv_capture_v2", RecvCapture.self)
        recvFreeVideo = symbol("NDIlib_recv_free_video_v2", RecvFreeVideo.self)
        recvDestroy = symbol("NDIlib_recv_destroy", Destroy.self)
        sendCreate = symbol("NDIlib_send_create", SendCreate.self)
        sendVideo = symbol("NDIlib_send_send_video_v2", SendVideo.self)
        sendConnections = symbol("NDIlib_send_get_no_connections", SendConnections.self)
        sendAudio = symbol("NDIlib_send_send_audio_v2", SendAudio.self)
        sendDestroy = symbol("NDIlib_send_destroy", Destroy.self)
        location = Bundle.main.bundlePath
        return findCreate != nil && recvCreate != nil && sendCreate != nil
    }()
    #else
    /// Screens may load software signed by other companies, so it loads only the copy built into it or one signed by
    /// NDI's maker, and never another file left under that name.
    private static func isGenuine(_ path: String) -> Bool {
        if let own = Bundle.main.privateFrameworksPath, path.hasPrefix(own + "/") { return true }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let maker = "anchor apple generic and certificate leaf[subject.OU] = \"W8U66ET244\""
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(maker as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// Loads the runtime once. False when NDI is not installed.
    lazy var available: Bool = {
        for path in Self.searchPaths where FileManager.default.fileExists(atPath: path) && Self.isGenuine(path) {
            guard let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { continue }
            func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
            guard let initialize = symbol("NDIlib_initialize", Initialize.self), initialize() else { continue }
            findCreate = symbol("NDIlib_find_create_v2", FindCreate.self)
            findWait = symbol("NDIlib_find_wait_for_sources", FindWait.self)
            findSources = symbol("NDIlib_find_get_current_sources", FindSources.self)
            findDestroy = symbol("NDIlib_find_destroy", Destroy.self)
            recvCreate = symbol("NDIlib_recv_create_v3", RecvCreate.self)
            recvCapture = symbol("NDIlib_recv_capture_v2", RecvCapture.self)
            recvFreeVideo = symbol("NDIlib_recv_free_video_v2", RecvFreeVideo.self)
            recvDestroy = symbol("NDIlib_recv_destroy", Destroy.self)
            sendCreate = symbol("NDIlib_send_create", SendCreate.self)
            sendVideo = symbol("NDIlib_send_send_video_v2", SendVideo.self)
            sendConnections = symbol("NDIlib_send_get_no_connections", SendConnections.self)
            sendAudio = symbol("NDIlib_send_send_audio_v2", SendAudio.self)
            sendDestroy = symbol("NDIlib_send_destroy", Destroy.self)
            location = path
            return findCreate != nil && recvCreate != nil && sendCreate != nil
        }
        return false
    }()
    #endif

    private var discovery = NDIDiscovery()

    /// Where to look for sources, from Settings › Inputs. A change starts the search again.
    func setDiscovery(_ next: NDIDiscovery) {
        lock.lock()
        defer { lock.unlock() }
        guard next != discovery else { return }
        discovery = next
        if let finder { findDestroy?(finder) }
        finder = nil
    }

    /// NDI sources seen on the network now.
    func sources() -> [String] {
        guard available, let findCreate, let findSources else { return [] }
        lock.lock()
        defer { lock.unlock() }
        if finder == nil {
            // NDIlib_find_create_t: show_local_sources (bool), p_groups, p_extra_ips.
            let settings = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: 8)
            settings.initializeMemory(as: UInt8.self, repeating: 0, count: 24)
            settings.storeBytes(of: discovery.showLocalSources, as: Bool.self)
            let groups = discovery.groups.isEmpty ? nil : strdup(discovery.groups)
            let addresses = discovery.extraIPs.isEmpty ? nil : strdup(discovery.extraIPs)
            settings.storeBytes(of: groups.map { UnsafePointer($0) }, toByteOffset: 8, as: UnsafePointer<CChar>?.self)
            settings.storeBytes(of: addresses.map { UnsafePointer($0) }, toByteOffset: 16, as: UnsafePointer<CChar>?.self)
            finder = findCreate(settings)
            settings.deallocate()
            free(groups)
            free(addresses)
            _ = findWait?(finder, 1000)
        }
        var count: UInt32 = 0
        guard let list = findSources(finder, &count) else { return [] }
        // NDIlib_source_t is two pointers: the name, then its address.
        return (0..<Int(count)).compactMap { index in
            list.load(fromByteOffset: index * 16, as: UnsafePointer<CChar>?.self).map { String(cString: $0) }
        }
    }

    /// A receiver that keeps the newest frame of one source as a picture.
    final class Receiver: @unchecked Sendable {
        let name: String
        private var handle: OpaquePointer?
        private var running = true
        private let lock = NSLock()
        private var latest: CGImage?
        var lastRequest = Date()

        init?(name: String) {
            let runtime = NDIRuntime.shared
            guard runtime.available, let create = runtime.recvCreate else { return nil }
            self.name = name
            let source = strdup(name)
            let receiverName = strdup("Screens")
            defer { free(source); free(receiverName) }
            // NDIlib_recv_create_v3_t: source (name, address), color_format, bandwidth, allow_video_fields, p_ndi_recv_name.
            let settings = UnsafeMutableRawPointer.allocate(byteCount: 40, alignment: 8)
            settings.initializeMemory(as: UInt8.self, repeating: 0, count: 40)
            settings.storeBytes(of: UnsafePointer(source), toByteOffset: 0, as: UnsafePointer<CChar>?.self)
            settings.storeBytes(of: Int32(0), toByteOffset: 16, as: Int32.self)      // BGRX/BGRA
            settings.storeBytes(of: Int32(100), toByteOffset: 20, as: Int32.self)    // highest bandwidth
            settings.storeBytes(of: false, toByteOffset: 24, as: Bool.self)
            settings.storeBytes(of: UnsafePointer(receiverName), toByteOffset: 32, as: UnsafePointer<CChar>?.self)
            handle = create(settings)
            settings.deallocate()
            guard handle != nil else { return nil }
            Thread.detachNewThread { [weak self] in self?.loop() }
        }

        private func loop() {
            let runtime = NDIRuntime.shared
            let frame = UnsafeMutableRawPointer.allocate(byteCount: 72, alignment: 8)
            defer { frame.deallocate() }
            while true {
                lock.lock()
                let active = running
                lock.unlock()
                guard active, let capture = runtime.recvCapture else { break }
                frame.initializeMemory(as: UInt8.self, repeating: 0, count: 72)
                let type = capture(handle, frame, nil, nil, 500)
                guard type == 1 else { continue }
                let width = Int(frame.load(fromByteOffset: 0, as: Int32.self))
                let height = Int(frame.load(fromByteOffset: 4, as: Int32.self))
                let stride = Int(frame.load(fromByteOffset: 48, as: Int32.self))
                if let data = frame.load(fromByteOffset: 40, as: UnsafeMutableRawPointer?.self), width > 0, height > 0, stride >= width * 4 {
                    let copy = Data(bytes: data, count: stride * height) as CFData
                    if let provider = CGDataProvider(data: copy),
                       let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
                        lock.lock(); latest = image; lock.unlock()
                    }
                }
                runtime.recvFreeVideo?(handle, frame)
            }
            runtime.recvDestroy?(handle)
        }

        var frame: CGImage? {
            lock.lock(); defer { lock.unlock() }
            lastRequest = Date()
            return latest
        }

        func stop() { lock.lock(); running = false; lock.unlock() }
    }

    /// Sends frames under one source name.
    final class Sender: @unchecked Sendable {
        private var handle: OpaquePointer?
        private var name: UnsafeMutablePointer<CChar>?

        init?(name: String) {
            let runtime = NDIRuntime.shared
            guard runtime.available, let create = runtime.sendCreate else { return nil }
            self.name = strdup(name)
            // NDIlib_send_create_t: p_ndi_name, p_groups, clock_video, clock_audio.
            let settings = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: 8)
            settings.initializeMemory(as: UInt8.self, repeating: 0, count: 24)
            settings.storeBytes(of: UnsafePointer(self.name), toByteOffset: 0, as: UnsafePointer<CChar>?.self)
            settings.storeBytes(of: false, toByteOffset: 16, as: Bool.self)
            handle = create(settings)
            settings.deallocate()
            guard handle != nil else { free(self.name); return nil }
        }

        deinit {
            NDIRuntime.shared.sendDestroy?(handle)
            free(name)
        }

        var connections: Int { Int(NDIRuntime.shared.sendConnections?(handle, 0) ?? 0) }

        /// Sends one BGRA frame. With alpha the receiver keys the picture; without, the alpha is ignored.
        func send(_ buffer: CVPixelBuffer, alpha: Bool, fps: Int) {
            guard let send = NDIRuntime.shared.sendVideo else { return }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
            let frame = UnsafeMutableRawPointer.allocate(byteCount: 72, alignment: 8)
            defer { frame.deallocate() }
            frame.initializeMemory(as: UInt8.self, repeating: 0, count: 72)
            func fourCC(_ text: String) -> UInt32 { text.utf8.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) } }
            frame.storeBytes(of: Int32(CVPixelBufferGetWidth(buffer)), toByteOffset: 0, as: Int32.self)
            frame.storeBytes(of: Int32(CVPixelBufferGetHeight(buffer)), toByteOffset: 4, as: Int32.self)
            frame.storeBytes(of: fourCC(alpha ? "BGRA" : "BGRX"), toByteOffset: 8, as: UInt32.self)
            frame.storeBytes(of: Int32(fps * 1000), toByteOffset: 12, as: Int32.self)
            frame.storeBytes(of: Int32(1000), toByteOffset: 16, as: Int32.self)
            frame.storeBytes(of: Float(0), toByteOffset: 20, as: Float.self)
            frame.storeBytes(of: Int32(1), toByteOffset: 24, as: Int32.self)                   // progressive
            frame.storeBytes(of: Int64.max, toByteOffset: 32, as: Int64.self)                  // synthesize timecode
            frame.storeBytes(of: base, toByteOffset: 40, as: UnsafeMutableRawPointer.self)
            frame.storeBytes(of: Int32(CVPixelBufferGetBytesPerRow(buffer)), toByteOffset: 48, as: Int32.self)
            send(handle, frame)
        }

        /// Sends planar float sound: each channel's frames one after another.
        func sendAudio(_ planar: UnsafePointer<Float>, channels: Int, frames: Int, rate: Int) {
            guard let send = NDIRuntime.shared.sendAudio, channels > 0, frames > 0 else { return }
            // NDIlib_audio_frame_v2_t: sample_rate, no_channels, no_samples, timecode, p_data, channel_stride_in_bytes,
            // p_metadata, timestamp.
            let frame = UnsafeMutableRawPointer.allocate(byteCount: 56, alignment: 8)
            defer { frame.deallocate() }
            frame.initializeMemory(as: UInt8.self, repeating: 0, count: 56)
            frame.storeBytes(of: Int32(rate), toByteOffset: 0, as: Int32.self)
            frame.storeBytes(of: Int32(channels), toByteOffset: 4, as: Int32.self)
            frame.storeBytes(of: Int32(frames), toByteOffset: 8, as: Int32.self)
            frame.storeBytes(of: Int64.max, toByteOffset: 16, as: Int64.self)                  // synthesize timecode
            frame.storeBytes(of: UnsafeMutableRawPointer(mutating: planar), toByteOffset: 24, as: UnsafeMutableRawPointer.self)
            frame.storeBytes(of: Int32(frames * 4), toByteOffset: 32, as: Int32.self)
            send(handle, frame)
        }
    }
}

/// The NDI outputs that carry Screens' sound, reached from the sound engine's thread.
final class NDIAudioFeed: @unchecked Sendable {
    static let shared = NDIAudioFeed()
    private let lock = NSLock()
    private var senders: [NDIRuntime.Sender] = []

    var count: Int { lock.lock(); defer { lock.unlock() }; return senders.count }

    func set(_ list: [NDIRuntime.Sender]) { lock.lock(); senders = list; lock.unlock() }

    func send(_ planar: UnsafePointer<Float>, channels: Int, frames: Int, rate: Int) {
        lock.lock()
        let list = senders
        lock.unlock()
        for sender in list { sender.sendAudio(planar, channels: channels, frames: frames, rate: rate) }
    }
}
