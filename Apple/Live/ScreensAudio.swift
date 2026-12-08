import AVFoundation
import Combine
import os
#if os(macOS)
import AudioToolbox
import CoreAudio
#endif

/// The one sound engine every Screens sound plays through. Music, video sound, clips, audio inputs and the test tone
/// mix onto Screens' own channels here. Settings › Audio then sends those channels to the main output's device
/// channels with its level and delay, to headphones at the desk (Listen), and with the picture to NDI and SDI.
/// Mute, solo and the test tone are for checking the room's wiring and are never saved.
@MainActor
final class ScreensAudio: ObservableObject {
    static let shared = ScreensAudio()

    let engine = AVAudioEngine()
    private let delay = AVAudioUnitDelay()
    private var tone: AVAudioSourceNode?
    private let toneChannel = OSAllocatedUnfairLock(initialState: 0)
    /// Screens' channels at the main device's rate.
    private(set) var format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private var routing = AudioRouting()
    private var built = false
    /// Something has asked to play, so the engine keeps running.
    private var wanted = false
    private var rebuildHandlers: [() -> Void] = []
    private var observers: [NSObjectProtocol] = []
    private var meterTimer: Timer?
    /// Changes Screens makes itself can announce a new configuration; those are ignored for a moment.
    private var quietUntil = Date.distantPast
    private let mixPeaks = PeakMeter(channels: 16)
    private let listen = ListenOutput()
    private let broadcast = BroadcastAudio()

    @Published private(set) var running = false
    @Published private(set) var issue: String?
    @Published private(set) var deviceName = "Mac's default output"
    @Published private(set) var deviceChannels = 2
    @Published private(set) var muted: Set<Int> = []
    @Published private(set) var soloed: Set<Int> = []
    /// The Screens channel playing the test tone, from 1, or 0 for none.
    @Published private(set) var testToneChannel = 0

    private init() {
        delay.wetDryMix = 100
        delay.feedback = 0
        delay.lowPassCutoff = 20000
        delay.bypass = true
        engine.attach(delay)
    }

    var channelCount: Int { Int(format.channelCount) }

    /// Called whenever the engine is rebuilt for a new device or channel count, so sources made for Screens' channels
    /// make their nodes again.
    func onRebuild(_ handler: @escaping () -> Void) { rebuildHandlers.append(handler) }

    /// Starts the engine for a sound that is about to play.
    func start() throws {
        wanted = true
        if !built { rebuild() }
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            running = true
            issue = nil
            applyChannelMap()
            startMeters()
        } catch {
            running = false
            issue = "The sound output could not start: " + error.localizedDescription
            throw StudioError(issue!)
        }
    }

    /// Follows Settings › Audio. A new device or channel count rebuilds the engine; levels, delay and routing apply at once.
    func apply(_ next: AudioRouting) {
        let previous = routing
        routing = next
        if !built || next.outputDeviceUID != previous.outputDeviceUID || next.channelCount != previous.channelCount {
            if built || wanted { rebuild() }
        } else {
            applyChannelMap()
        }
        engine.mainMixerNode.outputVolume = Float(AudioRouting.loudness(next.masterLevel))
        delay.delayTime = next.outputDelayMS / 1000
        delay.bypass = next.outputDelayMS <= 0
        listen.apply(deviceUID: next.listenDeviceUID, level: Float(AudioRouting.loudness(next.listenLevel)))
        broadcast.apply(enabled: next.broadcastAudio, level: Float(AudioRouting.loudness(next.broadcastLevel)),
                        delayMS: next.broadcastDelayMS, routes: next.broadcastRoutes)
        if next.broadcastAudio || !next.listenDeviceUID.isEmpty { try? start() }
    }

    private func rebuild() {
        quietUntil = Date().addingTimeInterval(1)
        let wasRunning = engine.isRunning
        engine.stop()
        #if os(macOS)
        chooseDevice()
        #endif
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        let rate = hardware.sampleRate > 0 ? hardware.sampleRate : 48000
        deviceChannels = max(1, Int(hardware.channelCount))
        format = Self.format(rate: rate, channels: routing.channelCount)
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.disconnectNodeOutput(delay)
        engine.connect(engine.mainMixerNode, to: delay, format: format)
        engine.connect(delay, to: engine.outputNode, format: format)
        if let tone { engine.detach(tone) }
        let tone = makeTone(format)
        engine.attach(tone)
        engine.connect(tone, to: engine.mainMixerNode, format: format)
        self.tone = tone
        installMixTap()
        built = true
        observeChanges()
        rebuildHandlers.forEach { $0() }
        if wasRunning || wanted {
            do {
                try engine.start()
                running = true
                issue = nil
                startMeters()
            } catch {
                running = false
                issue = "The sound output could not start: " + error.localizedDescription
            }
        }
        applyChannelMap()
    }

    /// Discrete channels, so channel 3 stays channel 3 instead of becoming a surround speaker.
    nonisolated static func format(rate: Double, channels: Int) -> AVAudioFormat {
        if channels <= 2 { return AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(max(1, channels)))! }
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels))!
        return AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
    }

    #if os(macOS)
    private func chooseDevice() {
        guard let unit = engine.outputNode.audioUnit else { return }
        var device: AudioDeviceID = 0
        if !routing.outputDeviceUID.isEmpty, let chosen = AudioDevices.deviceID(for: routing.outputDeviceUID) {
            device = chosen
            deviceName = routing.outputDeviceName.isEmpty ? (AudioDevices.name(for: routing.outputDeviceUID) ?? "Sound output") : routing.outputDeviceName
        } else {
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
            deviceName = routing.outputDeviceUID.isEmpty ? "Mac's default output" : routing.outputDeviceName + " (not connected)"
        }
        guard device != 0 else { return }
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
    }
    #endif

    /// Sends each Screens channel to the device channels the routing grid chose, leaving out muted channels and, while
    /// any channel is soloed, every channel that is not.
    private func applyChannelMap() {
        #if os(macOS)
        guard built, let unit = engine.outputNode.audioUnit else { return }
        let count = routing.channelCount
        var map: [Int32] = routing.outputRoutes(deviceChannels: deviceChannels).map { route in
            guard route > 0, route <= count, audible(route) else { return -1 }
            return Int32(route - 1)
        }
        guard !map.isEmpty else { return }
        let size = UInt32(map.count * MemoryLayout<Int32>.size)
        if AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Global, 0, &map, size) != noErr {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 0, &map, size)
        }
        #endif
    }

    private func audible(_ channel: Int) -> Bool { !muted.contains(channel) && (soloed.isEmpty || soloed.contains(channel)) }

    private func makeTone(_ format: AVAudioFormat) -> AVAudioSourceNode {
        let state = toneChannel
        let rate = format.sampleRate
        var phase = 0.0
        return AVAudioSourceNode(format: format) { silence, _, frames, data -> OSStatus in
            let channel = state.withLock { $0 }
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            for buffer in buffers { buffer.mData?.initializeMemory(as: UInt8.self, repeating: 0, count: Int(buffer.mDataByteSize)) }
            guard channel > 0, channel <= buffers.count, let samples = buffers[channel - 1].mData?.assumingMemoryBound(to: Float.self) else {
                silence.pointee = true
                return noErr
            }
            // A 1 kHz sine at -20 dBFS, the usual level for lining up a mixer.
            let step = 2 * Double.pi * 1000 / rate
            for frame in 0..<Int(frames) {
                samples[frame] = Float(sin(phase)) * 0.1
                phase += step
                if phase > 2 * .pi { phase -= 2 * .pi }
            }
            return noErr
        }
    }

    /// One tap on the mix feeds the meters, the Listen output and NDI and SDI sound.
    private func installMixTap() {
        let peaks = mixPeaks
        let listen = listen
        let broadcast = broadcast
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            let planar = (0..<channels).map { UnsafePointer(data[$0]) }
            for (index, samples) in planar.enumerated() { peaks.record(index, samples, frames: frames) }
            listen.push(planar, frames: frames, rate: buffer.format.sampleRate)
            broadcast.push(planar, frames: frames, rate: buffer.format.sampleRate)
        }
    }

    private func startMeters() {
        guard meterTimer == nil else { return }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.running != self.engine.isRunning { self.running = self.engine.isRunning }
            }
        }
    }

    private func observeChanges() {
        guard observers.isEmpty else { return }
        // A device unplugged or changed stops the engine; build it again on what is there now.
        observers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, Date() > self.quietUntil else { return }
                let hardware = self.engine.outputNode.outputFormat(forBus: 0)
                guard !self.engine.isRunning || hardware.sampleRate != self.format.sampleRate || Int(hardware.channelCount) != self.deviceChannels else { return }
                self.rebuild()
            }
        })
    }

    // MARK: Checking the room

    /// What one Screens channel (from 1) reads now, as its meter in Settings › Audio shows.
    func meter(_ channel: Int) -> MeterReading {
        let readings = mixPeaks.read()
        return channel >= 1 && channel <= min(channelCount, readings.count) ? readings[channel - 1] : .silent
    }

    /// The loudest of Screens' channels, as the meter under the main Level shows.
    var mixMeter: MeterReading { mixPeaks.read().prefix(channelCount).reduce(MeterReading.silent) { $0.louder($1) } }

    func setMonitor(channel: Int, mute: Bool?, solo: Bool?) throws {
        guard (1...channelCount).contains(channel) else { throw StudioError("Screens mixes on \(channelCount) channels. Choose one from 1 to \(channelCount).") }
        if let mute { if mute { muted.insert(channel) } else { muted.remove(channel) } }
        if let solo { if solo { soloed.insert(channel) } else { soloed.remove(channel) } }
        applyChannelMap()
    }

    func setTestTone(_ channel: Int) throws {
        guard channel == 0 || (1...channelCount).contains(channel) else { throw StudioError("Choose a channel from 1 to \(channelCount), or 0 to stop the tone.") }
        if channel > 0 { try start() }
        testToneChannel = channel
        toneChannel.withLock { $0 = channel }
    }

    var statusRecord: JSONRecord {
        var result: JSONRecord = ["running": running, "device_name": deviceName, "device_channels": deviceChannels, "sample_rate": format.sampleRate,
                                  "channel_count": channelCount, "meters": mixPeaks.read().prefix(channelCount).map(\.decibels),
                                  "clipping": mixPeaks.read().prefix(channelCount).map(\.clipped),
                                  "muted": muted.sorted(), "soloed": soloed.sorted(), "test_tone_channel": testToneChannel,
                                  "device_routes": routing.outputRoutes(deviceChannels: deviceChannels),
                                  "listen_running": listen.running, "broadcast_receivers": NDIAudioFeed.shared.count]
        result["issue"] = issue ?? listen.issue
        return result
    }

    func register(in store: StudioStore) {
        let status = CommandField.structure([
            CommandField("running", "boolean", "The sound engine is running."),
            CommandField("device_name", "string", "The main output device in use."),
            CommandField("device_channels", "integer", "How many output channels the device has."),
            CommandField("device_routes", "array", "For each device channel, the Screens channel it plays, or 0.", items: ["type": "integer"]),
            CommandField("sample_rate", "number", "Samples per second."),
            CommandField("channel_count", "integer", "How many channels Screens mixes on."),
            CommandField("meters", "array", "Each Screens channel's meter in dBFS: 0 is the loudest a sample can be, -120 is silence. It falls back 20 dB a second after a peak.", items: ["type": "number"]),
            CommandField("clipping", "array", "For each Screens channel, whether its red clip light is on: the sound reached 0 dBFS in the last moment and distorted.", items: ["type": "boolean"]),
            CommandField("muted", "array", "Muted Screens channels.", items: ["type": "integer"]),
            CommandField("soloed", "array", "Soloed Screens channels. While any is soloed only they play.", items: ["type": "integer"]),
            CommandField("test_tone_channel", "integer", "The Screens channel playing the test tone, or 0."),
            CommandField("listen_running", "boolean", "Headphones at the desk are hearing the mix."),
            CommandField("broadcast_receivers", "integer", "NDI outputs receiving sound."),
            CommandField("issue", "string", "Why sound cannot play.", required: false)
        ])
        store.registerNativeTool(name: "get_audio_output_status", description: "Read the sound engine as Settings › Audio shows it: the device in use and its channels, each Screens channel's meter, the mute, solo and test tone switches, and whether Listen and NDI sound are running. get_audio_routing reads the saved settings.",
                                 inputs: CommandField.structure([]), outputSchema: status, readOnly: true) { [self] _ in statusRecord }
        store.registerNativeTool(name: "set_audio_channel_monitor", description: "Mute or solo one Screens channel at the main output, as the M and S buttons in Settings › Audio do, to find which speaker or mixer channel is which. They are not saved.",
                                 inputs: CommandField.structure([CommandField("channel", "integer", "Screens channel, from 1.", min: 1, max: 16),
                                                                 CommandField("mute", "boolean", "Silence it at the main output.", required: false),
                                                                 CommandField("solo", "boolean", "Play only soloed channels.", required: false)]),
                                 outputSchema: status) { [self] args in
            try setMonitor(channel: (args["channel"] as? NSNumber)?.intValue ?? 0, mute: args["mute"] as? Bool, solo: args["solo"] as? Bool)
            return statusRecord
        }
        store.registerNativeTool(name: "set_audio_test_tone", description: "Play a steady 1 kHz test tone on one Screens channel at the main output, as the T buttons in Settings › Audio do, or stop it with channel 0.",
                                 inputs: CommandField.structure([CommandField("channel", "integer", "Screens channel, from 1, or 0 to stop.", min: 0, max: 16)]),
                                 outputSchema: status) { [self] args in
            try setTestTone((args["channel"] as? NSNumber)?.intValue ?? 0)
            return statusRecord
        }
    }
}

/// Headphones or a monitor at the desk hearing Screens channels 1 and 2, on a device of the operator's choosing.
private final class ListenOutput: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var ring: AudioRing?
    private var level: Float = 1
    private var deviceUID = ""
    private var engine: AVAudioEngine?
    private(set) var running = false
    private(set) var issue: String?

    @MainActor func apply(deviceUID uid: String, level next: Float) {
        lock.withLockUnchecked { level = next }
        guard uid != deviceUID else { return }
        deviceUID = uid
        engine?.stop()
        engine = nil
        running = false
        issue = nil
        lock.withLockUnchecked { ring = nil }
        guard !uid.isEmpty else { return }
        #if os(macOS)
        let engine = AVAudioEngine()
        if var device = AudioDevices.deviceID(for: uid), let unit = engine.outputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        } else {
            issue = "The Listen device isn't connected."
            return
        }
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48000, channels: 2)!
        let ring = AudioRing(channels: 2, sampleRate: format.sampleRate)
        lock.withLockUnchecked { self.ring = ring }
        let reader = AudioRing.Reader()
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frames, data -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            let targets = buffers.compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }
            ring.read(reader, into: targets, frames: Int(frames), cushion: 2048, delay: 0)
            let gain = self?.lock.withLockUnchecked { self?.level ?? 1 } ?? 1
            for target in targets { for frame in 0..<Int(frames) { target[frame] *= gain } }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            self.engine = engine
            running = true
        } catch {
            issue = "Listen could not start: " + error.localizedDescription
        }
        #endif
    }

    /// Called on the mix tap's thread.
    func push(_ planar: [UnsafePointer<Float>], frames: Int, rate: Double) {
        guard let ring = lock.withLockUnchecked({ ring }) else { return }
        ring.write(Array(planar.prefix(2)) + (planar.count == 1 ? planar : []), frames: frames)
    }
}

/// Screens channels sent with the picture to every NDI output (and to SDI once its driver is built in), with their
/// own routing, level and delay.
private final class BroadcastAudio: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var enabled = false
    private var level: Float = 1
    private var delayMS = 0.0
    private var routes: [Int] = [1, 2]
    private var ring: AudioRing?
    private var reader = AudioRing.Reader()
    private var scratch: UnsafeMutablePointer<Float>?
    private var scratchSize = 0

    @MainActor func apply(enabled: Bool, level: Float, delayMS: Double, routes: [Int]) {
        lock.withLockUnchecked {
            self.enabled = enabled
            self.level = level
            self.delayMS = delayMS
            if routes.count != self.routes.count { ring = nil }
            self.routes = routes
        }
    }

    /// Called on the mix tap's thread.
    func push(_ planar: [UnsafePointer<Float>], frames: Int, rate: Double) {
        lock.withLockUnchecked {
            guard enabled, NDIAudioFeed.shared.count > 0 || SDIOutputs.audioSink != nil, !routes.isEmpty else { return }
            if ring == nil || ring?.sampleRate != rate {
                ring = AudioRing(channels: routes.count, sampleRate: rate)
                reader = AudioRing.Reader()
            }
            guard let ring else { return }
            let needed = frames * routes.count
            if scratchSize < needed {
                scratch?.deallocate()
                scratch = UnsafeMutablePointer<Float>.allocate(capacity: needed)
                scratchSize = needed
            }
            guard let scratch else { return }
            // Route and level each NDI and SDI channel, then hold it back by the delay.
            for (index, route) in routes.enumerated() {
                let target = scratch + index * frames
                if route > 0, route <= planar.count {
                    for frame in 0..<frames { target[frame] = planar[route - 1][frame] * level }
                } else {
                    target.update(repeating: 0, count: frames)
                }
            }
            ring.write((0..<routes.count).map { UnsafePointer(scratch + $0 * frames) }, frames: frames)
            let outputs = (0..<routes.count).map { scratch + $0 * frames }
            guard ring.read(reader, into: outputs, frames: frames, cushion: 0, delay: Int(delayMS / 1000 * rate)) else { return }
            NDIAudioFeed.shared.send(UnsafePointer(scratch), channels: routes.count, frames: frames, rate: Int(rate))
            SDIOutputs.audioSink?(UnsafePointer(scratch), routes.count, frames, rate)
        }
    }
}
