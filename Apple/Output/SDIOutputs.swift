import AVFoundation
import Foundation

/// Blackmagic DeckLink and UltraStudio output over SDI, with the card's keyer or as fill and key on two outputs.
///
/// Sending frames to a DeckLink card needs Blackmagic's Desktop Video SDK, whose headers are licensed separately
/// and are not part of this repository. The settings, commands and frame pipeline are here; the card driver plugs
/// in through `SDIBridge` once the SDK is added (see docs/additional-features.md). Until then each SDI output
/// reports that the SDK is needed, and Screens works normally otherwise.
@MainActor
protocol SDIBridge: AnyObject {
    var devices: [String] { get }
    func open(device: Int, keyDevice: Int?, mode: String, keying: SDIOutputSettings.Keying) throws
    func send(_ frame: CVPixelBuffer)
    func close()
}

@MainActor
final class SDIOutputs {
    static let shared = SDIOutputs()
    /// Set when the Desktop Video SDK bridge is built into the app.
    static var makeBridge: (() -> SDIBridge)?
    /// Where the bridge receives Screens' sound for SDI: planar samples, channel count, frames and sample rate, called
    /// from the sound engine's thread while Settings › Audio sends sound to SDI and NDI.
    nonisolated(unsafe) static var audioSink: ((UnsafePointer<Float>, Int, Int, Double) -> Void)?

    private struct Running {
        let bridge: SDIBridge
        let capture: FeedCapture
        let settings: SDIOutputSettings
        var task: Task<Void, Never>?
    }
    private var running: [String: Running] = [:]
    private var problems: [String: String] = [:]
    private weak var store: StudioStore?

    /// Whether Blackmagic's Desktop Video software is installed on this Mac.
    static var driverInstalled: Bool {
        #if os(macOS)
        FileManager.default.fileExists(atPath: "/Library/Frameworks/DeckLinkAPI.framework")
        #else
        // Blackmagic makes no Desktop Video driver for iPad.
        false
        #endif
    }

    /// Blackmagic devices the Mac can see. Their inputs appear as capture devices once Desktop Video is installed.
    static var deviceNames: [String] {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        return discovery.devices.filter { $0.manufacturer.localizedCaseInsensitiveContains("blackmagic") }.map(\.localizedName)
    }

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeTool(name: "list_sdi_devices", description: "List Blackmagic DeckLink and UltraStudio devices, whether Desktop Video is installed, whether SDI output is built into this copy of Screens, and each SDI output's state.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("driver_installed", "boolean", "Blackmagic Desktop Video is installed."),
                                    CommandField("output_built_in", "boolean", "This copy of Screens can send to SDI."),
                                    CommandField("devices", "array", "Device names, in output-number order.", items: ["type": "string"]),
                                    CommandField("outputs", "array", "Displays set to SDI and their state.", items: ["type": "object"]),
                                    CommandField("notes", "array", "What is needed.", items: ["type": "string"])
                                 ]), readOnly: true) { [self, weak store] _ in
            let bridgeDevices = Self.makeBridge.map { $0().devices } ?? []
            var notes: [String] = []
            #if os(macOS)
            if !Self.driverInstalled { notes.append("Install Blackmagic Desktop Video from blackmagicdesign.com/support.") }
            #else
            notes.append("Blackmagic's Desktop Video driver is made for Mac, not iPad, so SDI output runs from a Mac.")
            #endif
            if Self.makeBridge == nil { notes.append("SDI output needs the Blackmagic Desktop Video SDK built into Screens. Download the SDK from Blackmagic and add its Mac headers as described in docs/additional-features.md.") }
            let outputs: [JSONRecord] = (store?.showSetup.outputSettings ?? [:]).filter { $0.value.sdi.enabled }.map { id, settings in
                var record: JSONRecord = ["output_id": id, "sdi": settings.sdi.record, "running": running[id] != nil]
                record["problem"] = problems[id]
                return record
            }
            return ["driver_installed": Self.driverInstalled, "output_built_in": Self.makeBridge != nil,
                    "devices": bridgeDevices.isEmpty ? Self.deviceNames : bridgeDevices, "outputs": outputs, "notes": notes]
        }
    }

    func apply(_ setup: ShowSetup) {
        let wanted = setup.outputSettings.filter { $0.value.sdi.enabled }
        for (id, entry) in running where wanted[id]?.sdi != entry.settings {
            entry.task?.cancel()
            entry.bridge.close()
            running[id] = nil
        }
        problems = problems.filter { wanted[$0.key] != nil }
        for (id, settings) in wanted where running[id] == nil {
            guard let make = Self.makeBridge else { problems[id] = "SDI output needs the Blackmagic Desktop Video SDK built into Screens."; continue }
            let bridge = make()
            do {
                try bridge.open(device: settings.sdi.deviceIndex, keyDevice: settings.sdi.keying == .fillAndKey ? settings.sdi.keyDeviceIndex : nil,
                                mode: settings.sdi.mode, keying: settings.sdi.keying)
                let capture = try FeedCapture(size: settings.sdi.mode.hasPrefix("2160") ? .ultraHD : .fullHD, keyed: settings.sdi.keying != .none)
                var entry = Running(bridge: bridge, capture: capture, settings: settings.sdi)
                entry.task = Task { [weak self] in
                    while !Task.isCancelled {
                        if let output = self?.store?.ownOutputs.first(where: { $0.id == id }), let frame = capture.image(for: output) { bridge.send(frame) }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
                running[id] = entry
                problems[id] = nil
            } catch {
                problems[id] = error.localizedDescription
            }
        }
    }
}
