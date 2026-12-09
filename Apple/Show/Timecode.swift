import Foundation

/// Outside timecode that drives timelines, as ProPresenter's Timecode window does: LTC (SMPTE timecode carried as
/// sound) from one channel of an audio input, or MIDI Time Code from a MIDI source. It is saved with Settings › Inputs
/// and is off until the operator turns it on. Each timeline that follows timecode says when it starts
/// (set_timeline timecode_start), and it plays while the incoming time is inside it.
struct TimecodeSetup: Codable, Equatable {
    enum Source: String, CaseIterable, Codable {
        case audio, midi
        var title: String { self == .audio ? "Audio (LTC)" : "MIDI Time Code" }
    }

    /// Screens listens for timecode. Nothing listens until this is on.
    var enabled = false
    var source = Source.audio
    /// The sound input LTC arrives on. Empty uses the Mac's default input.
    var audioDeviceUID = ""
    /// The channel of that input carrying LTC, from 1.
    var audioChannel = 1
    /// The MIDI source sending MIDI Time Code. Empty listens to every source.
    var midiSource = ""
    var format = TimecodeFormat.automatic
    /// Seconds added to the incoming time before it is matched to timelines. It may be negative.
    var offset = 0.0

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, source, audioDeviceUID, audioChannel, midiSource, format, offset }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = values.value(.enabled, false)
        source = values.value(.source, Source.audio)
        audioDeviceUID = values.value(.audioDeviceUID, "")
        audioChannel = values.value(.audioChannel, 1)
        midiSource = values.value(.midiSource, "")
        format = values.value(.format, TimecodeFormat.automatic)
        offset = values.value(.offset, 0.0)
    }

    var record: JSONRecord {
        ["enabled": enabled, "source": source.rawValue, "audio_device_uid": audioDeviceUID, "audio_channel": audioChannel,
         "midi_source": midiSource, "format": format.rawValue, "offset": offset,
         "offset_text": Timecode.text(seconds: offset, frames: format.frameCount ?? 30)]
    }
}

/// How many frames a second of timecode counts. Automatic takes it from the signal.
enum TimecodeFormat: String, CaseIterable, Codable {
    case automatic = "auto", fps24 = "24", fps25 = "25", fps2997Drop = "29.97_drop", fps2997 = "29.97", fps30 = "30"

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .fps24: "24 fps"
        case .fps25: "25 fps"
        case .fps2997Drop: "29.97 fps drop frame"
        case .fps2997: "29.97 fps"
        case .fps30: "30 fps"
        }
    }

    /// Frame numbers in each second of timecode. 29.97 counts 30, as its frame numbers do.
    var frameCount: Int? {
        switch self {
        case .automatic: nil
        case .fps24: 24
        case .fps25: 25
        case .fps2997Drop, .fps2997, .fps30: 30
        }
    }
}

/// A moment of timecode: hours, minutes, seconds and frames.
struct Timecode: Equatable {
    var hours = 0, minutes = 0, seconds = 0, frames = 0
    /// Drop-frame timecode, which 29.97 fps video uses to keep its labels in step with the clock.
    var dropFrame = false

    /// Seconds since midnight of timecode, counting the given frames a second.
    func totalSeconds(frames count: Int) -> Double {
        Double(hours * 3600 + minutes * 60 + seconds) + Double(frames) / Double(max(1, count))
    }

    /// hh:mm:ss:ff, with a semicolon before the frames of drop-frame timecode.
    var text: String { String(format: "%02d:%02d:%02d%@%02d", hours, minutes, seconds, dropFrame ? ";" : ":", frames) }

    /// A number of seconds written as timecode, with a minus sign before it when it is negative.
    static func text(seconds: Double, frames count: Int) -> String {
        let count = max(1, count)
        let total = Int((abs(seconds) * Double(count)).rounded())
        let frames = total % count, whole = total / count
        let code = Timecode(hours: whole / 3600, minutes: whole / 60 % 60, seconds: whole % 60, frames: frames)
        return (seconds < 0 && total > 0 ? "-" : "") + code.text
    }

    /// Reads typed timecode: up to four numbers separated by colons, semicolons, periods or commas, read from the
    /// right as frames, seconds, minutes and hours when there are four, and seconds, minutes and hours when fewer.
    /// A leading minus makes it negative. Nil when it is not timecode.
    static func seconds(from text: String, frames count: Int) -> Double? {
        var words = text.trimmingCharacters(in: .whitespaces)
        let negative = words.hasPrefix("-")
        if negative { words.removeFirst() }
        let parts = words.split(omittingEmptySubsequences: false) { ":;.,".contains($0) }.map(String.init)
        guard (1...4).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let numbers = parts.compactMap(Int.init)
        guard numbers.count == parts.count else { return nil }
        var value: Double
        if numbers.count == 4 {
            guard numbers[3] < max(1, count) else { return nil }
            value = Double(numbers[0] * 3600 + numbers[1] * 60 + numbers[2]) + Double(numbers[3]) / Double(max(1, count))
        } else {
            value = numbers.reversed().enumerated().reduce(0) { $0 + Double($1.element) * pow(60, Double($1.offset)) }
        }
        if negative { value = -value }
        return value
    }
}

extension StudioSession {
    var timecode: TimecodeSetup {
        get { showSetup.inputs.timecode }
        set { showSetup.inputs.timecode = newValue }
    }
}

extension ShowCommands {
    static let timecodeCommands: [CommandDefinition] = [
        CommandDefinition("set_timecode_settings", "Change how Screens listens for outside timecode, as Settings › Inputs › Timecode does: turn it on or off, LTC from a channel of a sound input or MIDI Time Code from a MIDI source, the frame rate and an offset. While it is on and timecode arrives, each timeline that follows timecode (set_timeline timecode) plays in step with it whenever the incoming time is inside that timeline. get_timecode reads what is arriving. Only the inputs given change.",
                          [CommandField("enabled", "boolean", "Listen for timecode. Off until the operator turns it on.", required: false),
                           CommandField("source", "string", "audio listens for LTC on a sound input's channel; midi listens for MIDI Time Code.", required: false, choices: TimecodeSetup.Source.allCases.map(\.rawValue)),
                           CommandField("audio_device_uid", "string", "For audio: the sound input's uid from get_timecode audio_devices. Empty uses the Mac's default input.", required: false),
                           CommandField("audio_channel", "integer", "For audio: the input's channel carrying LTC, from 1.", required: false, min: 1, max: 64),
                           CommandField("midi_source", "string", "For midi: the MIDI source's name from list_midi_devices. Empty listens to every source.", required: false),
                           CommandField("format", "string", "Frames a second. auto takes the rate from the signal.", required: false, choices: TimecodeFormat.allCases.map(\.rawValue)),
                           CommandField("offset", "number", "Seconds added to the incoming time before it is matched to timelines; negative moves it earlier.", required: false, min: -86_400, max: 86_400)],
                          result: CommandField.structure([CommandField("timecode", "object", "The timecode settings, as get_timecode returns them under settings.")]),
                          draftEdit: true) { state, args in
            var setup = state.session.timecode
            if let enabled = args.optionalFlag("enabled") { setup.enabled = enabled }
            if let source = args.optionalString("source") {
                guard let value = TimecodeSetup.Source(rawValue: source) else { throw StudioError("Choose audio or midi.") }
                setup.source = value
            }
            if let uid = args.optionalString("audio_device_uid") { setup.audioDeviceUID = uid }
            if let channel = args.optionalNumber("audio_channel") {
                guard channel >= 1, channel <= 64 else { throw StudioError("Choose channel 1 to 64.") }
                setup.audioChannel = Int(channel)
            }
            if let source = args.optionalString("midi_source") { setup.midiSource = source }
            if let format = args.optionalString("format") {
                guard let value = TimecodeFormat(rawValue: format) else { throw StudioError("Choose a frame rate: \(TimecodeFormat.allCases.map(\.rawValue).joined(separator: ", ")).") }
                setup.format = value
            }
            if let offset = args.optionalNumber("offset") {
                guard abs(offset) <= 86_400 else { throw StudioError("An offset is at most 24 hours either way.") }
                setup.offset = offset
            }
            state.session.timecode = setup
            return ["timecode": setup.record]
        }
    ]
}
