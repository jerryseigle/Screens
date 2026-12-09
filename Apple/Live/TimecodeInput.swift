import AVFoundation
import Combine
import Foundation

/// Listens for outside timecode and plays timelines in step with it, as ProPresenter's Timecode window does. LTC
/// arrives as sound on one channel of an audio input; MIDI Time Code arrives through MIDIControl. While timecode
/// runs, the first timeline of the service that follows timecode and holds the incoming time plays from that moment,
/// and stops when timecode stops or leaves it. Nothing listens until the operator turns timecode on, and nothing here
/// is saved: the settings are in TimecodeSetup.
@MainActor
final class TimecodeInput: ObservableObject {
    static let shared = TimecodeInput()

    /// The states the Timecode settings show, as ProPresenter names them.
    enum State: String, CaseIterable {
        case notEngaged = "not_engaged", stopped, playing, error
        var title: String {
            switch self {
            case .notEngaged: "Not engaged"
            case .stopped: "Stopped"
            case .playing: "Playing"
            case .error: "Error"
            }
        }
    }

    @Published private(set) var state = State.notEngaged
    /// The last timecode that arrived.
    @Published private(set) var current: Timecode?
    /// Frames a second the signal counts, once timecode has arrived.
    @Published private(set) var heardFrames: Int?
    /// The presentation whose timeline incoming timecode is playing.
    @Published private(set) var followingItemID: String?
    @Published private(set) var issue: String?
    /// The incoming time with the offset added, in seconds of timecode.
    private(set) var time: Double?
    /// What a stage layout's Timecode text shows: the incoming timecode, once any has arrived.
    nonisolated(unsafe) static var displayText: String?

    private weak var store: StudioStore?
    private var setup = TimecodeSetup()
    private var listener: LTCListener?
    private var listenerKey = ""
    private var lastHeard = Date.distantPast
    private var watchdog: Timer?
    /// A timeline the operator stopped while timecode was playing it. Timecode leaves it alone until it moves on.
    private var heldItemID: String?
    private var quarterFrames = MTCAssembler()
    private var sysex: [UInt8] = []

    /// Frames a second used to read timecode: the chosen format, or what the signal counts.
    var frameCount: Int { setup.format.frameCount ?? heardFrames ?? 30 }

    // MARK: Commands

    func register(in store: StudioStore) {
        self.store = store
        setup = store.showSetup.inputs.timecode
        let device = CommandField.structure([
            CommandField("uid", "string", "Pass as audio_device_uid."), CommandField("name", "string", "Its name."),
            CommandField("input_channels", "integer", "Channels it receives.")
        ])
        store.registerNativeTool(name: "get_timecode", description: "Read outside timecode as Settings › Inputs › Timecode shows it: the settings (set_timecode_settings), whether it is not engaged, stopped, playing or in error, the last timecode that arrived, its frame rate, the timeline it is playing, and the sound inputs and MIDI sources it can listen to.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("settings", "object", "enabled, source, audio_device_uid, audio_channel, midi_source, format, offset and offset_text."),
                                    CommandField("state", "string", "not_engaged (turned off), stopped (no timecode arriving), playing or error.", choices: State.allCases.map(\.rawValue)),
                                    CommandField("state_title", "string", "The state as the settings show it."),
                                    CommandField("timecode", "string", "The last timecode that arrived, as hh:mm:ss:ff.", required: false),
                                    CommandField("time", "number", "That moment with the offset added, in seconds of timecode, as timelines are matched to it.", required: false),
                                    CommandField("frames_per_second", "integer", "Frames a second used to read timecode: the format chosen, or what the signal counts."),
                                    CommandField("heard_frames_per_second", "integer", "Frames a second the signal counts.", required: false),
                                    CommandField("drop_frame", "boolean", "The signal is drop-frame timecode.", required: false),
                                    CommandField("following_item_id", "string", "The presentation whose timeline timecode is playing.", required: false),
                                    CommandField("following_title", "string", "Its title.", required: false),
                                    CommandField("issue", "string", "Why timecode cannot be heard.", required: false),
                                    CommandField("microphone_access", "string", "The operator's microphone permission, which LTC on a sound input needs.", choices: ["authorized", "denied", "restricted", "not_determined"]),
                                    CommandField("audio_devices", "array", "Sound inputs LTC can arrive on.", items: device),
                                    CommandField("midi_sources", "array", "MIDI sources that can send MIDI Time Code.", items: ["type": "string"])
                                 ]), readOnly: true) { [self] _ in statusRecord() }
    }

    func statusRecord() -> JSONRecord {
        var result: JSONRecord = ["settings": setup.record, "state": state.rawValue, "state_title": state.title,
                                  "frames_per_second": frameCount, "microphone_access": Self.microphoneAccess,
                                  "audio_devices": AudioDevices.all().filter { $0.inputChannels > 0 }.map { ["uid": $0.id, "name": $0.name, "input_channels": $0.inputChannels] },
                                  "midi_sources": MIDIControl.shared.sources.map(\.name)]
        result["timecode"] = current?.text
        result["time"] = time
        result["heard_frames_per_second"] = heardFrames
        result["drop_frame"] = current?.dropFrame
        result["following_item_id"] = followingItemID
        result["following_title"] = followingItemID.flatMap { id in store?.service.items.first { $0.id == id }?.title }
        result["issue"] = issue
        return result
    }

    static var microphoneAccess: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        default: "not_determined"
        }
    }

    // MARK: Listening

    /// Follows the saved settings: starts or stops listening, and moves to another input when it changes.
    func apply(_ next: TimecodeSetup) {
        setup = next
        guard next.enabled else { disengage(); return }
        watchdog = watchdog ?? {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkSignal() } }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }()
        if next.source == .audio {
            let key = "\(next.audioDeviceUID)#\(next.audioChannel)"
            guard listener == nil || key != listenerKey || state == .error else { return }
            listener?.stop()
            listener = nil
            listenerKey = key
            startListening(next)
        } else {
            listener?.stop()
            listener = nil
            listenerKey = ""
            if state == .error || state == .notEngaged { state = .stopped; issue = nil }
        }
        MIDIControl.shared.refresh()
    }

    private func startListening(_ setup: TimecodeSetup) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            fail("Screens is not allowed to hear sound inputs. Allow it in System Settings › Privacy & Security › Microphone.")
            return
        case .notDetermined:
            // The system asks the operator once; listening starts if they allow it.
            Task { @MainActor [weak self] in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                guard let self, self.setup.enabled, self.setup.source == .audio, self.listener == nil else { return }
                self.startListening(self.setup)
            }
            state = .stopped
            return
        default: break
        }
        do {
            listener = try LTCListener(deviceUID: setup.audioDeviceUID, channel: setup.audioChannel) { code, frames in
                Task { @MainActor in TimecodeInput.shared.receive(code, frames: frames, latency: 1) }
            }
            state = .stopped
            issue = nil
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ words: String) {
        state = .error
        issue = words
        release()
        ShowAutomation.shared.log("timecode", words, ok: false)
    }

    private func disengage() {
        listener?.stop()
        listener = nil
        listenerKey = ""
        watchdog?.invalidate()
        watchdog = nil
        release()
        heldItemID = nil
        state = .notEngaged
        issue = nil
        current = nil
        time = nil
        Self.displayText = nil
        quarterFrames = MTCAssembler()
        MIDIControl.shared.refresh()
    }

    /// Timecode that stops arriving stops the timeline it was playing, as a stopped playback rig does.
    private func checkSignal() {
        guard state == .playing, Date().timeIntervalSince(lastHeard) > 0.35 else { return }
        state = .stopped
        heldItemID = nil
        release()
    }

    // MARK: MIDI Time Code

    /// A MIDI Time Code quarter frame. Eight make a whole timecode, two frames after the moment it names.
    func midiQuarterFrame(_ byte: UInt8, from source: String) {
        guard listensTo(midi: source), let (code, frames) = quarterFrames.add(byte) else { return }
        receive(code, frames: frames, latency: 2)
    }

    /// A piece of a system exclusive message. A MIDI Time Code full frame, which a rig sends when it locates, moves
    /// the timeline without playing it.
    func midiSystemExclusive(_ bytes: [UInt8], status: UInt8, from source: String) {
        switch status {
        case 0: sysex = bytes
        case 1: sysex = bytes; return
        case 2: sysex += bytes; return
        default: sysex += bytes
        }
        defer { sysex = [] }
        guard listensTo(midi: source), let (code, frames) = MTCAssembler.fullFrame(sysex) else { return }
        current = code
        heardFrames = frames
        Self.displayText = code.text
        quarterFrames = MTCAssembler()
    }

    private func listensTo(midi source: String) -> Bool {
        setup.enabled && setup.source == .midi && (setup.midiSource.isEmpty || setup.midiSource == source)
    }

    // MARK: Following timelines

    /// A whole frame of timecode arrived. latency is how many frames after the moment it names it arrives.
    func receive(_ code: Timecode, frames: Int?, latency: Double) {
        guard setup.enabled else { return }
        current = code
        if let frames, heardFrames != frames { heardFrames = frames }
        lastHeard = Date()
        if state != .playing { state = .playing; issue = nil }
        Self.displayText = code.text
        let seconds = code.totalSeconds(frames: frameCount) + latency / Double(frameCount) + setup.offset
        time = seconds
        follow(seconds)
    }

    /// Plays the first timeline of the service that follows timecode and holds this moment, or stops the one that
    /// was playing when no timeline holds it.
    private func follow(_ time: Double) {
        guard let store else { return }
        let player = TimelinePlayer.shared
        let match = store.service.items.first { item in
            guard let timing = item.timing, timing.timecode == true else { return false }
            let start = timing.timecodeStart ?? 0
            return time >= start && time < start + player.length(of: item)
        }
        if heldItemID != nil, heldItemID != match?.id { heldItemID = nil }
        guard let match, match.id != heldItemID else { release(); return }
        if followingItemID != match.id {
            release()
            followingItemID = match.id
            ShowAutomation.shared.log("timecode", "Timecode is playing the timeline of " + match.title, ok: true)
        }
        player.chase(itemID: match.id, to: time - (match.timing?.timecodeStart ?? 0))
    }

    /// Stops the timeline timecode was playing.
    private func release() {
        guard let id = followingItemID else { return }
        followingItemID = nil
        if TimelinePlayer.shared.playing, TimelinePlayer.shared.itemID == id { TimelinePlayer.shared.stop() }
    }

    /// The operator stopped the timeline timecode is playing: leave it stopped until timecode moves on.
    func hold() {
        guard let id = followingItemID else { return }
        heldItemID = id
        followingItemID = nil
    }

    /// The operator played a timeline, so timecode may follow it again.
    func resume() { heldItemID = nil }
}

/// Hears LTC on one channel of a sound input and passes each whole frame on, from the audio thread.
final class LTCListener {
    private let engine = AVAudioEngine()
    private var decoder: LTCDecoder

    init(deviceUID: String, channel: Int, heard: @escaping (Timecode, Int?) -> Void) throws {
        #if os(macOS)
        if !deviceUID.isEmpty {
            guard var device = AudioDevices.deviceID(for: deviceUID) else { throw StudioError("That sound input is not connected. Connect it or choose another in Settings › Inputs › Timecode.") }
            if let unit = engine.inputNode.audioUnit {
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
        }
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw StudioError("No sound input is connected. Connect one, then choose it in Settings › Inputs › Timecode.") }
        guard channel <= Int(format.channelCount) else {
            throw StudioError("That sound input has \(format.channelCount) channel\(format.channelCount == 1 ? "" : "s"). Choose one of them.")
        }
        decoder = LTCDecoder(sampleRate: format.sampleRate)
        let pick = channel - 1
        input.installTap(onBus: 0, bufferSize: 512, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let codes = self.decoder.process(UnsafeBufferPointer(start: data[pick], count: Int(buffer.frameLength)))
            for code in codes { heard(code, self.decoder.frameCount) }
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw StudioError("That sound input could not start: \(error.localizedDescription)")
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Reads LTC (linear timecode) from sound. LTC sends 80 bits a frame in biphase mark code: the signal flips at the
/// start of every bit and flips again halfway through a 1. Each frame ends with a sync word, so the 64 bits before
/// it hold the hours, minutes, seconds and frames.
struct LTCDecoder {
    let sampleRate: Double
    /// Samples a bit lasts, learned from the signal.
    private(set) var bitLength: Double
    private var level: Float = 0
    private var high = false
    private var sinceFlip = 0.0
    private var halfBit = false
    private var bits: [UInt8] = []
    /// The highest frame number seen, which tells 24, 25 and 30 fps apart once a second has passed.
    private var highestFrame = 0

    static let syncWord: [UInt8] = [0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1]

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        bitLength = sampleRate / 2400
    }

    /// Frames a second the signal counts: from the highest frame number seen, or from how fast its bits come.
    var frameCount: Int? {
        if highestFrame >= 24 { return highestFrame >= 25 ? 30 : 25 }
        let rate = sampleRate / (bitLength * 80)
        return [24, 25, 30].min { abs(Double($0) - rate) < abs(Double($1) - rate) }
    }

    mutating func process(_ samples: UnsafeBufferPointer<Float>) -> [Timecode] {
        var found: [Timecode] = []
        for sample in samples {
            level = max(abs(sample), level * 0.9995)
            let threshold = max(level * 0.25, 0.003)
            sinceFlip += 1
            if !high, sample > threshold {
                high = true
            } else if high, sample < -threshold {
                high = false
            } else {
                continue
            }
            if let code = flip(after: sinceFlip) { found.append(code) }
            sinceFlip = 0
        }
        return found
    }

    /// The signal flipped after this many samples: a whole bit is a 0, two halves are a 1.
    private mutating func flip(after length: Double) -> Timecode? {
        if length > bitLength * 1.6 || length < bitLength * 0.2 {
            // Not timecode at the rate being followed; learn a new rate from a plausible whole bit.
            if length > bitLength * 1.6, length < sampleRate / 1500 { bitLength = length }
            halfBit = false
            return nil
        }
        if length > bitLength * 0.75 {
            halfBit = false
            bitLength = bitLength * 0.95 + length * 0.05
            return push(0)
        }
        if halfBit {
            halfBit = false
            return push(1)
        }
        halfBit = true
        return nil
    }

    private mutating func push(_ bit: UInt8) -> Timecode? {
        bits.append(bit)
        if bits.count > 80 { bits.removeFirst(bits.count - 80) }
        guard bits.count == 80, Array(bits[64...]) == Self.syncWord else { return nil }
        func value(_ start: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(bits[start + $1]) << $1 }
        }
        let code = Timecode(hours: value(48, 4) + 10 * value(56, 2), minutes: value(32, 4) + 10 * value(40, 3),
                            seconds: value(16, 4) + 10 * value(24, 3), frames: value(0, 4) + 10 * value(8, 2), dropFrame: bits[10] == 1)
        guard code.hours < 24, code.minutes < 60, code.seconds < 60, code.frames < 30 else { return nil }
        highestFrame = max(highestFrame, code.frames)
        return code
    }
}

/// Puts MIDI Time Code back together: eight quarter frames, each carrying four bits of the time, make a whole
/// timecode, and a full frame message carries one at once.
struct MTCAssembler {
    private var pieces = [Int](repeating: -1, count: 8)

    /// Frames a second from the rate bits MIDI Time Code sends with the hours.
    static func frames(rate: Int) -> (count: Int, drop: Bool) {
        switch rate {
        case 0: (24, false)
        case 1: (25, false)
        case 2: (30, true)
        default: (30, false)
        }
    }

    /// Adds a quarter frame's data byte. Returns the timecode once all eight pieces have arrived in order.
    mutating func add(_ byte: UInt8) -> (Timecode, Int)? {
        let piece = Int(byte >> 4) & 0x7, value = Int(byte & 0x0F)
        if piece == 0 { pieces = [Int](repeating: -1, count: 8) }
        pieces[piece] = value
        guard piece == 7, !pieces.contains(-1) else { return nil }
        let rate = Self.frames(rate: (pieces[7] >> 1) & 0x3)
        let code = Timecode(hours: pieces[6] | (pieces[7] & 0x1) << 4, minutes: pieces[4] | (pieces[5] & 0x3) << 4,
                            seconds: pieces[2] | (pieces[3] & 0x3) << 4, frames: pieces[0] | (pieces[1] & 0x1) << 4, dropFrame: rate.drop)
        pieces = [Int](repeating: -1, count: 8)
        guard code.hours < 24, code.minutes < 60, code.seconds < 60, code.frames < rate.count else { return nil }
        return (code, rate.count)
    }

    /// Reads a full frame message, F0 7F device 01 01 hh mm ss ff F7, with or without its F0 and F7.
    static func fullFrame(_ message: [UInt8]) -> (Timecode, Int)? {
        let bytes = message.filter { $0 != 0xF0 && $0 != 0xF7 }
        guard bytes.count == 8, bytes[0] == 0x7F, bytes[2] == 0x01, bytes[3] == 0x01 else { return nil }
        let rate = frames(rate: Int(bytes[4] >> 5) & 0x3)
        let code = Timecode(hours: Int(bytes[4] & 0x1F), minutes: Int(bytes[5]), seconds: Int(bytes[6]), frames: Int(bytes[7]), dropFrame: rate.drop)
        guard code.hours < 24, code.minutes < 60, code.seconds < 60, code.frames < rate.count else { return nil }
        return (code, rate.count)
    }
}
