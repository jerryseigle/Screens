import Foundation

/// Cameras, capture cards and sound coming into Screens, set up once in Settings › Inputs. A video input is a named
/// picture the operator puts on the Video layer, with the sound that comes with it. An audio input is a feed such as
/// a mixer or audio interface that plays through the main output by its mode, on no layer, so clearing a layer never
/// silences it. Both belong to this computer: the devices are plugged into it.
struct InputSetup: Codable, Equatable {
    var videoInputs: [VideoInput] = []
    var audioInputs: [AudioInput] = []
    /// Seconds input sound takes to fade in or out when it turns on or off.
    var fadeSeconds = 1.0
    var ndi = NDIDiscovery()
    /// Outside timecode that drives timelines, set up in Settings › Inputs › Timecode.
    var timecode = TimecodeSetup()

    init() {}

    private enum CodingKeys: String, CodingKey { case videoInputs, audioInputs, fadeSeconds, ndi, timecode }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        videoInputs = values.value(.videoInputs, [])
        audioInputs = values.value(.audioInputs, [])
        fadeSeconds = values.value(.fadeSeconds, 1.0)
        ndi = values.value(.ndi, NDIDiscovery())
        timecode = values.value(.timecode, TimecodeSetup())
    }

    var record: JSONRecord {
        ["video_inputs": videoInputs.map(\.record), "audio_inputs": audioInputs.map(\.record), "fade_seconds": fadeSeconds, "ndi": ndi.record, "timecode": timecode.record]
    }
}

/// Where Screens looks for NDI sources besides the local network's automatic discovery.
struct NDIDiscovery: Codable, Equatable {
    var showLocalSources = true
    /// Comma-separated NDI groups. Empty uses the public group.
    var groups = ""
    /// Comma-separated addresses of computers on other networks or subnets to ask for sources.
    var extraIPs = ""

    init() {}

    private enum CodingKeys: String, CodingKey { case showLocalSources, groups, extraIPs }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        showLocalSources = values.value(.showLocalSources, true)
        groups = values.value(.groups, "")
        extraIPs = values.value(.extraIPs, "")
    }

    var record: JSONRecord { ["local_sources": showLocalSources, "groups": groups, "extra_ips": extraIPs] }
}

/// One channel of an input device and where it plays.
struct InputChannel: Codable, Equatable {
    /// The device's input channel, from 1.
    var number: Int
    var on = true
    /// Trim for this channel alone, in decibels.
    var gainDB = 0.0
    /// The Screens channels it plays on, from 1. Channel 1 is left and 2 is right.
    var to: [Int]

    init(number: Int, on: Bool = true, gainDB: Double = 0, to: [Int]) {
        self.number = number
        self.on = on
        self.gainDB = gainDB
        self.to = to
    }

    private enum CodingKeys: String, CodingKey { case number, on, gainDB, to }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        number = values.value(.number, 1)
        on = values.value(.on, true)
        gainDB = values.value(.gainDB, 0.0)
        to = values.value(.to, [number])
    }

    var record: JSONRecord { ["channel": number, "on": on, "gain_db": gainDB, "screens_channels": to] }
}

/// Sound coming in on an audio device: which of its channels play, how loud, how late and where.
struct InputSound: Codable, Equatable {
    /// A Core Audio input device's unique ID from list_audio_devices. Empty means none chosen.
    var deviceUID = ""
    var deviceName = ""
    /// The whole input's level, in decibels.
    var levelDB = 0.0
    /// Holds the sound back to line it up with a camera's picture, in milliseconds.
    var delayMS = 0.0
    var channels: [InputChannel] = []
    /// Whether it also comes out of the main output. Every input that is on goes to streams and recordings either way.
    /// Nil has never been chosen: it plays in the room unless that would make a loop.
    var inRoom: Bool?

    static let levelRange = -60.0...12.0
    static let gainRange = -60.0...24.0
    static let delayRange = 0.0...1000.0

    init() {}

    init(deviceUID: String, deviceName: String, channelCount: Int) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        channels = Self.defaultChannels(count: channelCount)
    }

    /// A mono device plays in both ears; otherwise the first channel goes left, the second right, and the rest
    /// to the Screens channel of the same number, switched off until the operator wants them.
    static func defaultChannels(count: Int) -> [InputChannel] {
        guard count > 0 else { return [] }
        if count == 1 { return [InputChannel(number: 1, to: [1, 2])] }
        return (1...count).map { InputChannel(number: $0, on: $0 <= 2, to: [$0]) }
    }

    private enum CodingKeys: String, CodingKey { case deviceUID, deviceName, levelDB, delayMS, channels, inRoom }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        deviceUID = values.value(.deviceUID, "")
        deviceName = values.value(.deviceName, "")
        levelDB = values.value(.levelDB, 0.0)
        delayMS = values.value(.delayMS, 0.0)
        channels = values.value(.channels, [])
        inRoom = values.value(.inRoom, nil)
    }

    var record: JSONRecord {
        ["device_uid": deviceUID, "device_name": deviceName, "level_db": levelDB, "delay_ms": delayMS, "channels": channels.map(\.record),
         "plays_in": inRoom.map { $0 ? "room_and_stream" : "stream" } ?? "auto"]
    }

    /// Applies the sound fields of a create or update command.
    mutating func apply(_ args: CommandValues) throws {
        if let uid = args.optionalString("audio_device_uid") {
            if uid != deviceUID {
                deviceUID = uid
                deviceName = uid.isEmpty ? "" : (AudioDeviceNames.resolve(uid) ?? uid)
                channels = uid.isEmpty ? [] : Self.defaultChannels(count: AudioDeviceNames.inputChannels(uid))
            }
        }
        if let level = args.optionalNumber("level_db") {
            guard Self.levelRange.contains(level) else { throw StudioError("Choose a level from -60 to 12 dB.") }
            levelDB = level
        }
        if let delay = args.optionalNumber("delay_ms") {
            guard Self.delayRange.contains(delay) else { throw StudioError("Choose a delay from 0 to 1,000 milliseconds.") }
            delayMS = delay
        }
        switch args.optionalString("plays_in") {
        case "stream": inRoom = false
        case "room_and_stream": inRoom = true
        case "auto": inRoom = nil
        default: break
        }
    }

    /// Switches every channel on or off together, or returns their routing to automatic.
    mutating func setAllChannels(_ args: CommandValues) throws {
        guard !channels.isEmpty else { throw StudioError("Choose a sound device for this input first.") }
        if let on = args.optionalFlag("on") { for index in channels.indices { channels[index].on = on } }
        if let preset = args.optionalString("preset") {
            guard preset == "auto" else { throw StudioError("The only routing preset is auto.") }
            let automatic = Self.defaultChannels(count: channels.count)
            for index in channels.indices { channels[index].to = automatic[index].to }
        }
    }

    /// Changes one channel's switch, trim or Screens channels.
    mutating func setChannel(_ args: CommandValues, screensChannels: Int) throws {
        let number = args.integer("channel", default: 0)
        guard let index = channels.firstIndex(where: { $0.number == number }) else {
            throw StudioError("This input has no channel \(number). get_inputs lists its channels.")
        }
        if let on = args.optionalFlag("on") { channels[index].on = on }
        if let gain = args.optionalNumber("gain_db") {
            guard Self.gainRange.contains(gain) else { throw StudioError("Choose a trim from -60 to 24 dB.") }
            channels[index].gainDB = gain
        }
        if let targets = args.raw["screens_channels"] as? [NSNumber] {
            let list = targets.map(\.intValue)
            guard list.allSatisfy({ (1...screensChannels).contains($0) }) else {
                throw StudioError("Screens has \(screensChannels) channels. Choose channels from 1 to \(screensChannels).")
            }
            channels[index].to = Array(Set(list)).sorted()
        }
    }
}

/// A named camera, capture card, NDI source or app window, ready to put on the Video layer.
struct VideoInput: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    /// A camera's unique ID, or ndi:… or window:… from list_live_sources.
    var sourceID: String
    /// What the source was called when it was chosen, shown while it is disconnected.
    var sourceName = ""
    var mirrored = false
    /// Show the whole picture inside the screen instead of filling it.
    var fit = false
    /// Sound that comes with the picture, such as a capture card's audio. It plays while the input is on screen.
    var sound = InputSound()

    init(name: String, sourceID: String, sourceName: String) {
        self.name = name
        self.sourceID = sourceID
        self.sourceName = sourceName
    }

    private enum CodingKeys: String, CodingKey { case id, name, sourceID, sourceName, mirrored, fit, sound }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = values.value(.id, UUID().uuidString)
        name = values.value(.name, "Camera")
        sourceID = values.value(.sourceID, "")
        sourceName = values.value(.sourceName, "")
        mirrored = values.value(.mirrored, false)
        fit = values.value(.fit, false)
        sound = values.value(.sound, InputSound())
    }

    /// The picture as the Video layer shows it.
    var source: LiveSourceRef {
        var source = LiveSourceRef.parse(sourceID) ?? LiveSourceRef(kind: .camera, id: sourceID, name: name)
        source.name = name
        source.inputID = id
        source.mirrored = mirrored ? true : nil
        source.fit = fit ? true : nil
        return source
    }

    var record: JSONRecord {
        ["video_input_id": id, "name": name, "source_id": sourceID, "source_name": sourceName, "mirrored": mirrored, "fit": fit, "sound": sound.record]
    }
}

/// A sound feed, such as a mixer or audio interface, for streams and recordings and, when the operator wants it, the
/// room. Like ProPresenter's audio inputs it sits on no layer: its mode alone turns it on and off.
struct AudioInput: Identifiable, Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case off, on
        case autoOff = "auto_off"
        case autoOn = "auto_on"

        var title: String {
            switch self {
            case .off: "Off"
            case .on: "On"
            case .autoOff: "Auto Off"
            case .autoOn: "Auto On"
            }
        }

        /// What the mode does, in the words the Inputs page shows under it.
        var detail: String {
            switch self {
            case .off: "Silent until someone turns it on."
            case .on: "Plays until someone turns it off, even during videos."
            case .autoOff: "Plays, and fades out by itself while a video with sound plays."
            case .autoOn: "Plays only while a linked camera is on an audience screen."
            }
        }
    }

    var id = UUID().uuidString
    var name: String
    var mode = Mode.off
    /// The video inputs whose appearance turns this input on in Auto On.
    var linkedVideoInputIDs: [String] = []
    var sound = InputSound()
    /// The mixer sends Screens' own music and videos back with everything else. While this input is on, streams use the
    /// mixer's copy, so nothing is heard twice.
    var hasScreensSound = false

    init(name: String, sound: InputSound) {
        self.name = name
        self.sound = sound
    }

    private enum CodingKeys: String, CodingKey { case id, name, mode, linkedVideoInputIDs, sound, hasScreensSound }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = values.value(.id, UUID().uuidString)
        name = values.value(.name, "Audio input")
        mode = values.value(.mode, .off)
        linkedVideoInputIDs = values.value(.linkedVideoInputIDs, [])
        sound = values.value(.sound, InputSound())
        hasScreensSound = values.value(.hasScreensSound, false)
    }

    var record: JSONRecord {
        ["audio_input_id": id, "name": name, "mode": mode.rawValue, "linked_video_input_ids": linkedVideoInputIDs, "sound": sound.record,
         "has_screens_sound": hasScreensSound]
    }
}

extension KeyedDecodingContainer {
    /// A stored value, or the fallback when it is missing or written by a copy of Screens this one cannot read.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? fallback }
}

extension AudioDeviceNames {
    /// How many input channels a sound device has. The Mac app sets it from Core Audio.
    nonisolated(unsafe) static var inputChannels: (String) -> Int = { _ in 2 }
}

extension StudioSession {
    var inputs: InputSetup {
        get { showSetup.inputs }
        set { showSetup.inputs = newValue }
    }

    func videoInput(_ id: String) throws -> VideoInput {
        guard let input = inputs.videoInputs.first(where: { $0.id == id }) else { throw StudioError("Video input not found: \(id). get_inputs lists them.") }
        return input
    }
}

extension ShowCommands {
    static let videoInputID = CommandField("video_input_id", "string", "Video input from get_inputs.")
    static let audioInputID = CommandField("audio_input_id", "string", "Audio input from get_inputs.")

    /// The sound fields video and audio inputs share.
    static let soundFields = [
        CommandField("audio_device_uid", "string", "Sound device from list_audio_devices' inputs. Empty plays no sound. Choosing a device sets up its channels.", required: false),
        CommandField("level_db", "number", "The input's level in decibels. 0 plays it as it comes in.", required: false, min: InputSound.levelRange.lowerBound, max: InputSound.levelRange.upperBound),
        CommandField("delay_ms", "number", "Hold the sound back this many milliseconds, to line it up with a camera's picture.", required: false, min: 0, max: 1000),
        CommandField("plays_in", "string", "Where it is heard while it is on: stream sends it only to streams, recordings, NDI and SDI, which keeps a mixer feed from looping back through the speakers; room_and_stream also plays it on the main output; auto plays it in the room unless it comes from the device the room's sound goes to.",
                     required: false, choices: ["auto", "stream", "room_and_stream"])
    ]
    static let hasScreensSound = CommandField("has_screens_sound", "boolean", "The mixer sends Screens' own music and videos back with everything else. While this input is on, streams and recordings use the mixer's copy, so nothing is heard twice.", required: false)

    static let inputResult = CommandField.structure([CommandField("inputs", "object", "Every video input, audio input and input setting, as get_inputs returns them.")])

    static let inputCommands: [CommandDefinition] = [
        CommandDefinition("get_inputs", "Read Settings › Inputs: each video input (its source, look and sound), each audio input (its device, mode, linked cameras, level, delay and channels), how long input sound fades and where NDI sources are found. get_input_audio_status reads what is sounding now.",
                          [], result: inputResult, readOnly: true) { state, _ in
            ["inputs": state.session.inputs.record]
        },
        CommandDefinition("create_video_input", "Add a video input in Settings › Inputs › Video: a named camera, capture card, NDI source or app window the Controls drawer's Video tab and show_video_input put on the Video layer.",
                          [CommandField("name", "string", "Name volunteers see, such as Center camera.", required: false),
                           CommandField("source_id", "string", "Source from list_live_sources.")] + soundFields,
                          result: CommandField.structure([videoInputID]), draftEdit: true) { state, args in
            let source = args.string("source_id")
            guard !source.isEmpty else { throw StudioError("Choose a camera, capture card, NDI source or window from list_live_sources.") }
            let named = args.optionalString("name").map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let name = named.isEmpty ? uniqueName("Camera", taken: state.session.inputs.videoInputs.map(\.name)) : named
            try StudioValidation.name(name, "Video input name")
            var input = VideoInput(name: name, sourceID: source, sourceName: LiveSourceRef.parse(source)?.name ?? (VideoInputNames.resolve(source) ?? source))
            try input.sound.apply(args)
            state.session.inputs.videoInputs.append(input)
            return ["video_input_id": input.id]
        },
        CommandDefinition("update_video_input", "Change a video input in Settings › Inputs › Video: its name, source, whether it is flipped or shown whole, and its sound device, level and delay. set_input_channel changes one sound channel.",
                          [videoInputID, CommandField("name", "string", "New name.", required: false),
                           CommandField("source_id", "string", "Source from list_live_sources.", required: false),
                           CommandField("mirrored", "boolean", "Flip the picture left to right.", required: false),
                           CommandField("fit", "boolean", "Show the whole picture inside the screen instead of filling it.", required: false)] + soundFields,
                          result: inputResult, draftEdit: true) { state, args in
            let index = try state.session.inputs.videoInputs.index(of: args.string("video_input_id"), "Video input")
            var input = state.session.inputs.videoInputs[index]
            if let name = args.optionalString("name") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                try StudioValidation.name(trimmed, "Video input name")
                input.name = trimmed
            }
            if let source = args.optionalString("source_id"), !source.isEmpty, source != input.sourceID {
                input.sourceID = source
                input.sourceName = LiveSourceRef.parse(source)?.name ?? (VideoInputNames.resolve(source) ?? source)
            }
            if let mirrored = args.optionalFlag("mirrored") { input.mirrored = mirrored }
            if let fit = args.optionalFlag("fit") { input.fit = fit }
            try input.sound.apply(args)
            state.session.inputs.videoInputs[index] = input
            // A camera already on screen takes its new look at once.
            for output in state.session.outputs.indices where state.session.outputs[output].channels?.video?.liveSource?.inputID == input.id {
                state.session.outputs[output].channels?.video?.liveSource = input.source
                state.session.outputs[output].channels?.video?.itemTitle = input.name
            }
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("delete_video_input", "Remove a video input from Settings › Inputs › Video. Displays showing it keep the picture until their Video layer is cleared, and audio inputs stop following it.",
                          [videoInputID], result: inputResult, draftEdit: true) { state, args in
            let id = args.string("video_input_id")
            state.session.inputs.videoInputs.remove(at: try state.session.inputs.videoInputs.index(of: id, "Video input"))
            for index in state.session.inputs.audioInputs.indices { state.session.inputs.audioInputs[index].linkedVideoInputIDs.removeAll { $0 == id } }
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("move_video_input", "Change a video input's place in the Controls drawer's Video tab and in Settings › Inputs.",
                          [videoInputID, CommandField("index", "integer", "New position, from 0.", min: 0)], result: inputResult, draftEdit: true) { state, args in
            var list = state.session.inputs.videoInputs
            let input = list.remove(at: try list.index(of: args.string("video_input_id"), "Video input"))
            list.insert(input, at: min(max(0, args.integer("index", default: 0)), list.count))
            state.session.inputs.videoInputs = list
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("show_video_input", "Put a video input on the Video layer of one display or every display following the service, as clicking its tile in the Controls drawer's Video tab does. It sits under media and slides, and its sound plays while it is on an audience screen. Clear it with clear_output_channel and the video channel.",
                          [videoInputID, ShowCommands.anyOutput],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let input = try state.session.videoInput(args.string("video_input_id"))
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            for index in indices { state.session.outputs[index].playVideo(LiveCue.video(input.source)) }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("create_audio_input", "Add an audio input in Settings › Inputs › Audio: a mixer, audio interface or other sound device for streams and recordings. It starts on Auto Off unless mode says otherwise, so it steps aside while a video with sound plays and nothing is heard twice, and, unless plays_in says otherwise, stays out of the room so a mixer feed can never loop back through the speakers. Its mode, not any layer, turns it on, so Clear All never silences it.",
                          [CommandField("name", "string", "Name volunteers see, such as Sound desk.", required: false)] + soundFields
                            + [CommandField("mode", "string", "How it turns on.", required: false, choices: AudioInput.Mode.allCases.map(\.rawValue)), hasScreensSound],
                          result: CommandField.structure([audioInputID]), draftEdit: true) { state, args in
            let named = args.optionalString("name").map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let name = named.isEmpty ? uniqueName("Audio input", taken: state.session.inputs.audioInputs.map(\.name)) : named
            try StudioValidation.name(name, "Audio input name")
            var input = AudioInput(name: name, sound: InputSound())
            // The room already hears its mixer.
            input.sound.inRoom = false
            // Adding a mixer is the choice to hear it, and a video it sends back would be heard twice.
            input.mode = .autoOff
            try input.sound.apply(args)
            if let has = args.optionalFlag("has_screens_sound") { input.hasScreensSound = has }
            if let mode = args.optionalString("mode").flatMap(AudioInput.Mode.init(rawValue:)) { input.mode = mode }
            state.session.inputs.audioInputs.append(input)
            return ["audio_input_id": input.id]
        },
        CommandDefinition("update_audio_input", "Change an audio input in Settings › Inputs › Audio or the Controls drawer's Video tab: its name, sound device, level, delay and where it plays, whether it already has Screens' sound, its mode (off, on, auto_off, which steps aside while a video with sound plays, or auto_on, which plays only while a linked camera is on an audience screen) and the linked cameras. Changing the mode is how an operator turns the feed on or off during a service.",
                          [audioInputID, CommandField("name", "string", "New name.", required: false)] + soundFields
                            + [CommandField("mode", "string", "How it turns on.", required: false, choices: AudioInput.Mode.allCases.map(\.rawValue)), hasScreensSound,
                               CommandField("linked_video_input_ids", "array", "Video inputs whose appearance turns it on in auto_on.", required: false, items: ["type": "string"])],
                          result: inputResult, draftEdit: true) { state, args in
            let index = try state.session.inputs.audioInputs.index(of: args.string("audio_input_id"), "Audio input")
            var input = state.session.inputs.audioInputs[index]
            if let name = args.optionalString("name") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                try StudioValidation.name(trimmed, "Audio input name")
                input.name = trimmed
            }
            try input.sound.apply(args)
            if let has = args.optionalFlag("has_screens_sound") { input.hasScreensSound = has }
            if let mode = args.optionalString("mode").flatMap(AudioInput.Mode.init(rawValue:)) { input.mode = mode }
            if let linked = args.strings("linked_video_input_ids") {
                let known = Set(state.session.inputs.videoInputs.map(\.id))
                guard linked.allSatisfy(known.contains) else { throw StudioError("Link video inputs from get_inputs.") }
                input.linkedVideoInputIDs = linked
            }
            state.session.inputs.audioInputs[index] = input
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("delete_audio_input", "Remove an audio input from Settings › Inputs › Audio. Its sound stops at once.",
                          [audioInputID], result: inputResult, draftEdit: true) { state, args in
            state.session.inputs.audioInputs.remove(at: try state.session.inputs.audioInputs.index(of: args.string("audio_input_id"), "Audio input"))
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("set_input_channel", "Change one channel of a video input's sound or an audio input: switch it on or off, trim it, or choose the Screens channels it plays on (1 is left, 2 is right), as the input's channel row and routing grid do.",
                          [CommandField("input_id", "string", "A video_input_id or audio_input_id from get_inputs."),
                           CommandField("channel", "integer", "The device's input channel, from 1.", min: 1),
                           CommandField("on", "boolean", "Play this channel.", required: false),
                           CommandField("gain_db", "number", "Trim for this channel in decibels.", required: false, min: InputSound.gainRange.lowerBound, max: InputSound.gainRange.upperBound),
                           CommandField("screens_channels", "array", "Screens channels it plays on, from 1. Empty plays it nowhere.", required: false, items: ["type": "integer", "minimum": 1])],
                          result: inputResult, draftEdit: true) { state, args in
            let id = args.string("input_id")
            let count = state.session.showSetup.audio.channelCount
            if let index = state.session.inputs.videoInputs.firstIndex(where: { $0.id == id }) {
                try state.session.inputs.videoInputs[index].sound.setChannel(args, screensChannels: count)
            } else if let index = state.session.inputs.audioInputs.firstIndex(where: { $0.id == id }) {
                try state.session.inputs.audioInputs[index].sound.setChannel(args, screensChannels: count)
            } else {
                throw StudioError("Input not found: \(id). get_inputs lists them.")
            }
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("set_input_channels", "Change every channel of a video input's sound or an audio input at once: switch them all on or off, as Select All and None under its channels do, or return their routing to automatic, as Auto in its Routing sheet does (a mono device plays left and right; otherwise channel 1 plays left and 2 right).",
                          [CommandField("input_id", "string", "A video_input_id or audio_input_id from get_inputs."),
                           CommandField("on", "boolean", "Switch every channel on or off.", required: false),
                           CommandField("preset", "string", "Return the routing to automatic.", required: false, choices: ["auto"])],
                          result: inputResult, draftEdit: true) { state, args in
            let id = args.string("input_id")
            if let index = state.session.inputs.videoInputs.firstIndex(where: { $0.id == id }) {
                try state.session.inputs.videoInputs[index].sound.setAllChannels(args)
            } else if let index = state.session.inputs.audioInputs.firstIndex(where: { $0.id == id }) {
                try state.session.inputs.audioInputs[index].sound.setAllChannels(args)
            } else {
                throw StudioError("Input not found: \(id). get_inputs lists them.")
            }
            return ["inputs": state.session.inputs.record]
        },
        CommandDefinition("set_input_settings", "Change the settings at the foot of Settings › Inputs: how long input sound fades in and out, and where Screens looks for NDI sources.",
                          [CommandField("fade_seconds", "number", "Seconds input sound fades when it turns on or off.", required: false, min: 0, max: 10),
                           CommandField("ndi_local_sources", "boolean", "Show NDI sources from this Mac.", required: false),
                           CommandField("ndi_groups", "string", "Comma-separated NDI groups to look in. Empty uses the public group.", required: false),
                           CommandField("ndi_extra_ips", "string", "Comma-separated addresses of computers on other networks to ask for NDI sources.", required: false)],
                          result: inputResult, draftEdit: true) { state, args in
            if let fade = args.optionalNumber("fade_seconds") { state.session.inputs.fadeSeconds = fade }
            if let local = args.optionalFlag("ndi_local_sources") { state.session.inputs.ndi.showLocalSources = local }
            if let groups = args.optionalString("ndi_groups") { state.session.inputs.ndi.groups = groups.trimmingCharacters(in: .whitespaces) }
            if let ips = args.optionalString("ndi_extra_ips") { state.session.inputs.ndi.extraIPs = ips.trimmingCharacters(in: .whitespaces) }
            return ["inputs": state.session.inputs.record]
        }
    ]

    /// The first of Name, Name 2, Name 3… nobody has taken yet.
    static func uniqueName(_ base: String, taken: [String]) -> String {
        let used = Set(taken)
        if !used.contains(base) { return base }
        var number = 2
        while used.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}

/// Looks up a camera's name. The Mac app sets it from the connected devices.
enum VideoInputNames {
    nonisolated(unsafe) static var resolve: (String) -> String? = { _ in nil }
}
