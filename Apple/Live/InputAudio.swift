import AVFoundation
import Combine
import os
#if os(macOS)
import AppKit
#endif

/// Sends the sound coming into Screens to streams and recordings and, for the inputs that play in the room, the main
/// output. A mixer feed stays out of the room unless the operator asks for it, because the room already hears the
/// mixer and a feed coming back out of the speakers would loop. A video input's sound plays while that input is on an
/// audience screen. An audio input follows its mode alone (Off, On, Auto Off or Auto On), as ProPresenter's audio
/// inputs do, so clearing the Audio layer or pressing Clear All never cuts a mixer feed. Sound fades in and out over
/// the fade time in Settings › Inputs. Devices are opened only while something plays or a page shows their meters.
@MainActor
final class InputAudio: ObservableObject {
    static let shared = InputAudio()

    struct State: Equatable {
        /// The input should be heard now.
        var on: Bool
        /// Why, in words the Inputs page and the Video tab show.
        var reason: String
        /// It is also heard on the main output.
        var inRoom = true
        /// It plays in the room from the same device the room's sound goes to, so the sound can go round and round.
        var canLoop = false
    }

    @Published private(set) var states: [String: State] = [:]
    /// The audience displays showing each video input, by input ID, as the Inputs page and the Video tab mark it live.
    @Published private(set) var showing: [String: [String]] = [:]
    /// The operator's microphone permission, which every sound input needs: authorized, denied, restricted or not_determined.
    @Published private(set) var access = InputAudio.currentAccess()

    private weak var store: StudioStore?
    private var setup = InputSetup()
    private var outputs: [StudioOutput] = []
    /// A video's sound is playing, so inputs on Auto Off step aside.
    private var videoSound = false
    private var feeds: [String: Feed] = [:]
    private var meterWatchers = 0
    private var timer: Timer?
    private var observations: [AnyCancellable] = []
    private var lastNeeded: [String: Date] = [:]
    #if os(macOS)
    private var captures: [String: AudioCapture] = [:]
    #endif

    static func currentAccess() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        default: "not_determined"
        }
    }

    private init() {}

    func register(in store: StudioStore) {
        self.store = store
        let inputState = CommandField.structure([
            CommandField("input_id", "string", "A video_input_id or audio_input_id from get_inputs."),
            CommandField("kind", "string", "Video input sound or an audio input.", choices: ["video", "audio"]),
            CommandField("name", "string", "The input's name."),
            CommandField("on", "boolean", "It should be heard now."),
            CommandField("reason", "string", "Why it is on or off, as the Inputs page says."),
            CommandField("in_room", "boolean", "It plays on the main output as well as in streams and recordings."),
            CommandField("can_loop", "boolean", "It plays in the room and comes from the same sound device the room's sound goes to, or is the Mac's own microphone near its own speakers, so the sound could feed back."),
            CommandField("device_open", "boolean", "Its sound device is open."),
            CommandField("meters", "array", "Each of its channels' meter in dBFS as it comes in, while the device is open: 0 is the loudest a sample can be, -120 is silence.", items: ["type": "number"]),
            CommandField("clipping", "array", "For each of its channels, whether its red clip light is on: the sound reached 0 dBFS in the last moment and distorted.", items: ["type": "boolean"]),
            CommandField("level", "number", "The input's meter in dBFS as Screens plays it, after its channels' trims and its level, as the meter under its Volume shows."),
            CommandField("level_clipping", "boolean", "The red clip light on the meter under its Volume is on.")
        ])
        let status = CommandField.structure([
            CommandField("microphone_access", "string", "The operator's microphone permission, which sound inputs need.", choices: ["authorized", "denied", "restricted", "not_determined"]),
            CommandField("inputs", "array", "Each input with sound.", items: inputState)
        ])
        store.registerNativeTool(name: "get_input_audio_status", description: "Read what the sound inputs are doing now, as Settings › Inputs and the Controls drawer's Video tab show: whether each video input's sound and each audio input is on and why, and its meters.",
                                 inputs: CommandField.structure([]), outputSchema: status, readOnly: true) { [self] _ in statusRecord }
        store.registerNativeAsyncTool(name: "request_audio_input_access", description: "Ask the operator for microphone permission, which Screens needs to play sound from a mixer, audio interface or capture card. The system shows its own prompt the first time; the operator decides. Afterward the choice can only be changed in System Settings, Privacy & Security, Microphone.",
                                      inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            access = Self.currentAccess()
            evaluate()
            return statusRecord
        }
        store.registerNativeTool(name: "open_privacy_settings", description: "Open System Settings at Privacy & Security for camera, microphone or screen recording, as the Open Privacy Settings buttons in Settings › Inputs do, so the operator can allow Screens after saying no. Only the operator can change it there.",
                                 inputs: CommandField.structure([CommandField("kind", "string", "Which permission.", choices: ["camera", "microphone", "screen_recording"])]),
                                 outputSchema: CommandField.structure([CommandField("opened", "boolean", "System Settings opened.")])) { args in
            let anchors = ["camera": "Privacy_Camera", "microphone": "Privacy_Microphone", "screen_recording": "Privacy_ScreenCapture"]
            guard let anchor = anchors[args["kind"] as? String ?? ""] else { throw StudioError("Choose camera, microphone or screen_recording.") }
            #if os(macOS)
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + anchor) else { return ["opened": false] }
            return ["opened": NSWorkspace.shared.open(url)]
            #else
            return ["opened": false]
            #endif
        }
        ScreensAudio.shared.onRebuild { [weak self] in self?.rebuildFeeds() }
    }

    /// Follows the saved inputs and what is on each display.
    func start(_ store: StudioStore) {
        observations = [
            store.sessionChanges.map(\.showSetup.inputs).removeDuplicates().sink { [weak self] in self?.apply($0) },
            store.rawOutputChanges.sink { [weak self] outputs in
                self?.outputs = outputs
                self?.evaluate()
            },
            // Published just before it changes, so the value comes with it.
            MovieFrames.shared.$soundPlaying.removeDuplicates().sink { [weak self] in
                self?.videoSound = $0
                self?.evaluate()
            }
        ]
    }

    private func apply(_ next: InputSetup) {
        setup = next
        NDIRuntime.shared.setDiscovery(next.ndi)
        for (id, feed) in feeds {
            guard let sound = sound(for: id), !sound.deviceUID.isEmpty, sound.deviceUID == feed.deviceUID else { removeFeed(id); continue }
            feed.configure(sound, outputChannels: ScreensAudio.shared.channelCount, fade: next.fadeSeconds)
        }
        evaluate()
    }

    private func sound(for id: String) -> InputSound? {
        setup.videoInputs.first { $0.id == id }?.sound ?? setup.audioInputs.first { $0.id == id }?.sound
    }

    // MARK: When each input is heard

    /// Works out which inputs should be heard and fades each toward it.
    func evaluate() {
        access = Self.currentAccess()
        var next: [String: State] = [:]
        var live: [String: [String]] = [:]
        for input in setup.videoInputs {
            let screens = screensShowing(input)
            if !screens.isEmpty { live[input.id] = screens }
            guard !input.sound.deviceUID.isEmpty else { continue }
            next[input.id] = State(on: !screens.isEmpty, reason: screens.isEmpty ? "Plays while it is on screen" : "On " + screens.joined(separator: ", "))
        }
        if live != showing { showing = live }
        for input in setup.audioInputs {
            switch input.mode {
            case .off: next[input.id] = State(on: false, reason: "Off")
            case .on: next[input.id] = State(on: true, reason: "On")
            case .autoOff:
                next[input.id] = State(on: !videoSound, reason: videoSound ? "Stepped aside for a video with sound" : "On until a video with sound plays")
            case .autoOn:
                let linked = setup.videoInputs.filter { input.linkedVideoInputIDs.contains($0.id) }
                let showing = linked.first { !screensShowing($0).isEmpty }
                next[input.id] = State(on: showing != nil, reason: showing.map { $0.name + " is on screen" }
                                       ?? (linked.isEmpty ? "Link a camera to turn it on" : "Waiting for " + linked.map(\.name).joined(separator: " or ")))
            }
        }
        for (id, state) in next {
            guard let sound = sound(for: id) else { continue }
            if sound.deviceUID.isEmpty { next[id]?.reason = "No sound device chosen" }
            else if access != "authorized" { next[id]?.reason = "Needs microphone access" }
            else if AudioDevices.name(for: sound.deviceUID) == nil { next[id]?.reason = "Sound device not connected" }
            if state.on { lastNeeded[id] = Date() }
            let shared = comesFromRoom(sound.deviceUID)
            next[id]?.inRoom = sound.inRoom ?? !shared
            next[id]?.canLoop = shared && sound.inRoom == true
        }
        if next != states { states = next }
        ScreensAudio.shared.setOwnSoundInStream(!setup.audioInputs.contains { $0.hasScreensSound && next[$0.id]?.on == true && canHear($0.sound) })
        for (id, state) in next { setTarget(id, on: state.on) }
        for id in feeds.keys where next[id] == nil { feeds[id]?.setTarget(false) }
        manageDevices()
    }

    /// The input comes from the device the room's sound goes to, such as a mixer connected both ways by one cable, or is
    /// the Mac's own microphone near the Mac's own sound output.
    private func comesFromRoom(_ uid: String) -> Bool {
        let room = ScreensAudio.shared.outputDeviceUID
        guard !uid.isEmpty, !room.isEmpty else { return false }
        #if os(macOS)
        return uid == room || (AudioDevices.isBuiltIn(uid) && AudioDevices.isBuiltIn(room))
        #else
        return uid == room
        #endif
    }

    /// The input's device is there, allowed and has a channel switched on, so its sound really arrives.
    private func canHear(_ sound: InputSound) -> Bool {
        access == "authorized" && AudioDevices.name(for: sound.deviceUID) != nil && sound.levelDB > InputSound.levelRange.lowerBound
            && sound.channels.contains { $0.on && !$0.to.isEmpty }
    }

    /// Audience displays showing a video input, on the Video layer or in a live video object on the slide.
    private func screensShowing(_ input: VideoInput) -> [String] {
        outputs.filter { output in
            let look = output.displayLook
            guard look.stageLayoutID == nil else { return false }
            if look.visibleLayers.contains(.video), output.channels?.video?.liveSource?.inputID == input.id { return true }
            let slides = [look.visibleLayers.contains(.slide) ? output.visibleForeground : nil, output.channels?.announcement].compactMap { $0 }
            return slides.contains { cue in
                cue.slide.objects.contains { object in
                    object.hidden != true && object.style?.text("video_input_id") == input.sourceID
                        && (object.elementKind == .videoInput || object.style?.text("fill_style") == "video_input")
                }
            }
        }.map(\.name)
    }

    // MARK: Devices and feeds

    /// Pages showing meters open the devices while they are visible.
    func watchMeters(_ watching: Bool) {
        meterWatchers = max(0, meterWatchers + (watching ? 1 : -1))
        manageDevices()
    }

    private func setTarget(_ id: String, on: Bool) {
        guard let sound = sound(for: id), !sound.deviceUID.isEmpty else { feeds[id]?.setTarget(false); return }
        let inRoom = states[id]?.inRoom ?? true
        if on, feeds[id] == nil {
            guard let feed = makeFeed(id, sound, inRoom: inRoom) else { return }
            feeds[id] = feed
        } else if let feed = feeds[id], feed.inRoom != inRoom {
            replaceFeed(id, feed, sound, inRoom: inRoom)
        }
        feeds[id]?.setTarget(on, level: Float(pow(10, sound.levelDB / 20)))
    }

    private func makeFeed(_ id: String, _ sound: InputSound, inRoom: Bool) -> Feed? {
        #if os(macOS)
        guard access == "authorized", let capture = capture(sound.deviceUID) else { return nil }
        do { try ScreensAudio.shared.start() } catch { return nil }
        let feed = Feed(deviceUID: sound.deviceUID, ring: capture.ring, outputChannels: ScreensAudio.shared.channelCount, inRoom: inRoom)
        feed.configure(sound, outputChannels: ScreensAudio.shared.channelCount, fade: setup.fadeSeconds)
        attach(feed)
        startTimer()
        return feed
        #else
        return nil
        #endif
    }

    private func attach(_ feed: Feed) {
        let audio = ScreensAudio.shared
        audio.engine.attach(feed.node)
        let mixes = feed.inRoom ? [audio.streamMix, audio.roomMix] : [audio.streamMix]
        audio.engine.connect(feed.node, to: mixes.map { AVAudioConnectionPoint(node: $0, bus: $0.nextAvailableInputBus) },
                             fromBus: 0, format: feed.node.outputFormat(forBus: 0))
    }

    private func removeFeed(_ id: String) {
        guard let feed = feeds.removeValue(forKey: id) else { return }
        ScreensAudio.shared.engine.detach(feed.node)
    }

    /// Screens' channel count or device changed: every feed makes its node again for the new channels.
    private func rebuildFeeds() {
        for (id, feed) in feeds {
            guard let sound = sound(for: id) else { continue }
            replaceFeed(id, feed, sound, inRoom: feed.inRoom)
        }
        // A new main output can be the device an input comes from.
        Task { evaluate() }
    }

    private func replaceFeed(_ id: String, _ feed: Feed, _ sound: InputSound, inRoom: Bool) {
        ScreensAudio.shared.engine.detach(feed.node)
        let fresh = Feed(deviceUID: feed.deviceUID, ring: feed.ring, outputChannels: ScreensAudio.shared.channelCount, inRoom: inRoom)
        fresh.configure(sound, outputChannels: ScreensAudio.shared.channelCount, fade: setup.fadeSeconds)
        fresh.resume(from: feed)
        feeds[id] = fresh
        attach(fresh)
    }

    #if os(macOS)
    private func capture(_ uid: String) -> AudioCapture? {
        if let open = captures[uid] { return open }
        guard let capture = AudioCapture(uid: uid) else { return nil }
        captures[uid] = capture
        startTimer()
        return capture
    }
    #endif

    /// Opens the devices something needs, and closes the rest a few seconds after their sound has faded.
    private func manageDevices() {
        #if os(macOS)
        guard access == "authorized" else { return }
        var needed = Set(feeds.filter { !$0.value.silent }.map(\.value.deviceUID))
        if meterWatchers > 0 {
            needed.formUnion(setup.videoInputs.map(\.sound.deviceUID) + setup.audioInputs.map(\.sound.deviceUID))
        }
        needed.remove("")
        for uid in needed where captures[uid] == nil && AudioDevices.name(for: uid) != nil { _ = capture(uid) }
        let now = Date()
        for (id, feed) in feeds where feed.silent && now.timeIntervalSince(lastNeeded[id] ?? .distantPast) > max(3, setup.fadeSeconds + 1) {
            removeFeed(id)
        }
        let inUse = Set(feeds.values.map(\.deviceUID)).union(meterWatchers > 0 ? needed : [])
        for (uid, capture) in captures where !inUse.contains(uid) {
            capture.stop()
            captures[uid] = nil
        }
        if captures.isEmpty && feeds.isEmpty {
            timer?.invalidate()
            timer = nil
        }
        #endif
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        #if os(macOS)
        manageDevices()
        #endif
    }

    var statusRecord: JSONRecord {
        let inputs: [JSONRecord] = setup.videoInputs.filter { !$0.sound.deviceUID.isEmpty }.map { record($0.id, "video", $0.name, $0.sound) }
            + setup.audioInputs.map { record($0.id, "audio", $0.name, $0.sound) }
        return ["microphone_access": access, "inputs": inputs]
    }

    private func record(_ id: String, _ kind: String, _ name: String, _ sound: InputSound) -> JSONRecord {
        var open = false
        #if os(macOS)
        open = captures[sound.deviceUID] != nil
        #endif
        return ["input_id": id, "kind": kind, "name": name, "on": states[id]?.on ?? false, "reason": states[id]?.reason ?? "Off",
                "in_room": states[id]?.inRoom ?? true, "can_loop": states[id]?.canLoop ?? false, "device_open": open, "meters": channelMeters(id).map(\.decibels), "clipping": channelMeters(id).map(\.clipped),
                "level": meter(id).decibels, "level_clipping": meter(id).clipped]
    }

    // MARK: Meters

    /// What each of an input's channels reads now, as it comes in before its trim and level, as its channel rows show.
    /// Silent while its device is closed.
    func channelMeters(_ inputID: String) -> [MeterReading] {
        guard let sound = sound(for: inputID) else { return [] }
        #if os(macOS)
        let readings = captures[sound.deviceUID]?.peaks.read() ?? []
        #else
        let readings: [MeterReading] = []
        #endif
        return sound.channels.map { $0.number - 1 < readings.count ? readings[$0.number - 1] : .silent }
    }

    /// One channel of an input, from 1, as its channel row shows.
    func channelMeter(_ inputID: String, channel number: Int) -> MeterReading {
        guard let sound = sound(for: inputID), let index = sound.channels.firstIndex(where: { $0.number == number }) else { return .silent }
        let readings = channelMeters(inputID)
        return index < readings.count ? readings[index] : .silent
    }

    /// The input as Screens plays it: the loudest of its channels that are on, after their trims and the input's level,
    /// as the meter under its Volume shows.
    func meter(_ inputID: String) -> MeterReading {
        guard let sound = sound(for: inputID) else { return .silent }
        let readings = channelMeters(inputID)
        var result = MeterReading.silent
        for (index, channel) in sound.channels.enumerated() where channel.on && !channel.to.isEmpty && index < readings.count {
            result = result.louder(readings[index].adjusted(by: Float(channel.gainDB + sound.levelDB)))
        }
        return result
    }

    /// One input's sound on its way to the mixes: its device's ring, its channels, routing, level, delay and fade.
    private final class Feed: @unchecked Sendable {
        let deviceUID: String
        let ring: AudioRing
        /// It connects to the room mix as well as the stream mix.
        let inRoom: Bool
        private let reader = AudioRing.Reader()
        private(set) var node: AVAudioSourceNode!
        private let lock = OSAllocatedUnfairLock()
        private var target: Float = 0
        private var gain: Float = 0
        private var level: Float = 1
        private var step: Float = 1
        private var channelGains: [Float] = []
        private var routes: [[Int]] = []
        private var delayFrames = 0
        private let scratch: [UnsafeMutablePointer<Float>]
        private static let scratchFrames = 8192

        init(deviceUID: String, ring: AudioRing, outputChannels: Int, inRoom: Bool) {
            self.inRoom = inRoom
            self.deviceUID = deviceUID
            self.ring = ring
            scratch = (0..<ring.channels).map { _ in
                let buffer = UnsafeMutablePointer<Float>.allocate(capacity: Self.scratchFrames)
                buffer.initialize(repeating: 0, count: Self.scratchFrames)
                return buffer
            }
            let format = ScreensAudio.format(rate: ring.sampleRate, channels: outputChannels)
            node = AVAudioSourceNode(format: format) { [unowned self] silence, _, frames, data in
                render(silence: silence, frames: Int(frames), data: data)
            }
        }

        deinit { scratch.forEach { $0.deallocate() } }

        var silent: Bool { lock.withLockUnchecked { target == 0 && gain == 0 } }

        func configure(_ sound: InputSound, outputChannels: Int, fade: Double) {
            lock.withLockUnchecked {
                channelGains = (0..<ring.channels).map { index in
                    guard let channel = sound.channels.first(where: { $0.number == index + 1 }), channel.on else { return 0 }
                    return Float(pow(10, channel.gainDB / 20))
                }
                routes = (0..<ring.channels).map { index in
                    (sound.channels.first { $0.number == index + 1 }?.to ?? []).map { $0 - 1 }.filter { (0..<outputChannels).contains($0) }
                }
                delayFrames = Int(sound.delayMS / 1000 * ring.sampleRate)
                level = Float(pow(10, sound.levelDB / 20))
                if target > 0 { target = level }
                step = fade > 0 ? Float(1 / (fade * ring.sampleRate)) : 1
            }
        }

        func setTarget(_ on: Bool, level next: Float? = nil) {
            lock.withLockUnchecked {
                if let next { level = next }
                target = on ? level : 0
            }
        }

        /// Carries the fade on from the feed this one replaces.
        func resume(from previous: Feed) {
            let (target, gain) = previous.lock.withLockUnchecked { (previous.target, previous.gain) }
            lock.withLockUnchecked {
                self.target = target
                self.gain = gain
            }
        }

        private func render(silence: UnsafeMutablePointer<ObjCBool>, frames: Int, data: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
            let outputs = UnsafeMutableAudioBufferListPointer(data).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }
            outputs.forEach { $0.update(repeating: 0, count: frames) }
            let settings = lock.withLockUnchecked { (target, gain, step, channelGains, routes, delayFrames) }
            let target = settings.0
            var gain = settings.1
            let (step, gains, routes, delay) = (settings.2, settings.3, settings.4, settings.5)
            guard target > 0 || gain > 0 else {
                silence.pointee = true
                return noErr
            }
            let count = min(frames, Self.scratchFrames)
            // The fade's distance per sample scales with the level so a fade always takes the fade time.
            let rate = step * max(target, gain, 0.0001)
            ring.read(reader, into: scratch, frames: count, cushion: 1024, delay: delay)
            for frame in 0..<count {
                if gain < target { gain = min(target, gain + rate) } else if gain > target { gain = max(target, gain - rate) }
                for channel in 0..<scratch.count where gains[channel] > 0 && !routes[channel].isEmpty {
                    let sample = scratch[channel][frame] * gains[channel] * gain
                    for output in routes[channel] where output < outputs.count { outputs[output][frame] += sample }
                }
            }
            lock.withLockUnchecked { self.gain = gain }
            return noErr
        }
    }
}
