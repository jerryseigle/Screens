import Foundation

/// Where Screens sends its sound and how loud each part plays, set in Settings › Audio. Everything Screens plays
/// (music, video sound, clips, audio inputs and the test tone) mixes onto its own channels, which this routing sends to
/// the main output's device channels, to headphones at the desk, and with the picture to SDI and NDI. Music, video
/// sound and clips play on Screens channels 1 (left) and 2 (right); each input chooses its own.
struct AudioRouting: Codable, Equatable {
    /// A Core Audio device's unique ID, such as a USB interface or Dante Virtual Soundcard. Empty uses the Mac's default.
    var outputDeviceUID = ""
    var outputDeviceName = ""
    var musicLevel = 1.0
    var videoLevel = 1.0
    var clipLevel = 1.0
    var masterLevel = 1.0
    /// Lower the music while a video with sound plays.
    var duckMusicForVideo = true
    var tracks: [MusicTrack] = []
    /// How many channels Screens mixes on. Two is stereo; more lets inputs keep separate channels.
    var channelCount = 2
    /// Holds the main output back, to line the room's sound up with a delayed projector or screen.
    var outputDelayMS = 0.0
    /// For each of the main device's output channels, from the first, the Screens channel it plays (from 1), or 0 for
    /// none. Nil sends Screens channel 1 to the device's channel 1, 2 to 2, and so on.
    var outputMap: [Int]?
    /// Headphones or a monitor at the desk that hear what the room hears. Empty is off.
    var listenDeviceUID = ""
    var listenDeviceName = ""
    var listenLevel = 1.0
    /// Sound sent with the picture to NDI and SDI outputs.
    var broadcastAudio = false
    var broadcastLevel = 1.0
    var broadcastDelayMS = 0.0
    /// For each NDI and SDI channel, from the first, the Screens channel it carries, or 0 for none. Nil is one to one.
    var broadcastMap: [Int]?

    static let channelChoices = [2, 4, 6, 8, 16]
    static let delayRange = 0.0...2000.0

    init() {}

    private enum CodingKeys: String, CodingKey {
        case outputDeviceUID, outputDeviceName, musicLevel, videoLevel, clipLevel, masterLevel, duckMusicForVideo, tracks
        case channelCount, outputDelayMS, outputMap, listenDeviceUID, listenDeviceName, listenLevel
        case broadcastAudio, broadcastLevel, broadcastDelayMS, broadcastMap
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        outputDeviceUID = values.value(.outputDeviceUID, "")
        outputDeviceName = values.value(.outputDeviceName, "")
        musicLevel = values.value(.musicLevel, 1.0)
        videoLevel = values.value(.videoLevel, 1.0)
        clipLevel = values.value(.clipLevel, 1.0)
        masterLevel = values.value(.masterLevel, 1.0)
        duckMusicForVideo = values.value(.duckMusicForVideo, true)
        tracks = values.value(.tracks, [])
        channelCount = values.value(.channelCount, 2)
        outputDelayMS = values.value(.outputDelayMS, 0.0)
        outputMap = values.value(.outputMap, nil)
        listenDeviceUID = values.value(.listenDeviceUID, "")
        listenDeviceName = values.value(.listenDeviceName, "")
        listenLevel = values.value(.listenLevel, 1.0)
        broadcastAudio = values.value(.broadcastAudio, false)
        broadcastLevel = values.value(.broadcastLevel, 1.0)
        broadcastDelayMS = values.value(.broadcastDelayMS, 0.0)
        broadcastMap = values.value(.broadcastMap, nil)
    }

    /// How loud a level sounds. A gentle audio curve: half a slider is about 8 dB quieter, a clear and natural step
    /// down, so the top of a slider makes a difference without the bottom falling away too fast.
    static func loudness(_ level: Double) -> Double {
        level <= 0 ? 0 : pow(min(level, 1), 1.3)
    }

    /// A level slider's position in decibels, for readouts.
    static func decibels(_ level: Double) -> Double { level <= 0 ? -.infinity : 20 * log10(loudness(level)) }

    /// The Screens channel each of a device's output channels plays, from 1, or 0 for none.
    func outputRoutes(deviceChannels: Int) -> [Int] {
        Self.routes(outputMap, count: deviceChannels, screensChannels: channelCount)
    }

    /// The Screens channel each NDI and SDI channel carries.
    var broadcastRoutes: [Int] { Self.routes(broadcastMap, count: max(2, channelCount), screensChannels: channelCount) }

    static func routes(_ map: [Int]?, count: Int, screensChannels: Int) -> [Int] {
        (0..<max(0, count)).map { index in
            guard let map else { return index < screensChannels ? index + 1 : 0 }
            let route = index < map.count ? map[index] : 0
            return (1...screensChannels).contains(route) ? route : 0
        }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["output_device_uid": outputDeviceUID, "output_device_name": outputDeviceName, "music_level": musicLevel, "video_level": videoLevel,
                                  "clip_level": clipLevel, "master_level": masterLevel, "duck_music_for_video": duckMusicForVideo,
                                  "channel_count": channelCount, "output_delay_ms": outputDelayMS, "output_routing": outputMap == nil ? "auto" : "custom",
                                  "listen_device_uid": listenDeviceUID, "listen_device_name": listenDeviceName, "listen_level": listenLevel,
                                  "broadcast_audio": broadcastAudio, "broadcast_level": broadcastLevel, "broadcast_delay_ms": broadcastDelayMS,
                                  "broadcast_routes": broadcastRoutes, "broadcast_routing": broadcastMap == nil ? "auto" : "custom"]
        result["output_map"] = outputMap
        return result
    }
}

extension ShowCommands {
    static let audioRoutingResult = CommandField.structure([CommandField("routing", "object", "Routing and levels.")])

    static let audioOutputCommands: [CommandDefinition] = [
        CommandDefinition("get_audio_routing", "Read Settings › Audio: the main output device, its level, delay and channel routing, the music, video sound and clip levels, how many channels Screens mixes on, the Listen device for headphones at the desk, and SDI and NDI sound. get_audio_output_status reads the meters and the mute, solo and test tone switches.", [],
                          result: audioRoutingResult, readOnly: true) { state, _ in
            ["routing": state.session.showSetup.audio.record]
        },
        CommandDefinition("set_music_level", "Set how loud music plays, as the volume in the Controls drawer's Music tab does. While running another Mac it sets that Mac's music level.",
                          [CommandField("level", "number", "0 to 1.", min: 0, max: 1)],
                          result: audioRoutingResult, draftEdit: true) { state, args in
            state.session.showSetup.audio.musicLevel = args.number("level", default: 0.8)
            return ["routing": state.session.showSetup.audio.record]
        },
        CommandDefinition("set_audio_routing", "Change Settings › Audio: the main output device (such as a USB interface or Dante Virtual Soundcard), its level and delay, the music, video sound and clip levels, lowering music under videos, how many channels Screens mixes on, the Listen device and level, and whether SDI and NDI outputs carry sound, with their level and delay. set_audio_output_routing changes which channels go where.",
                          [CommandField("output_device_uid", "string", "Device from list_audio_devices. Empty uses the Mac's default output. Changing it returns the channel routing to automatic.", required: false),
                           CommandField("music_level", "number", "Music, 0 to 1.", required: false, min: 0, max: 1),
                           CommandField("video_level", "number", "Sound from videos, 0 to 1.", required: false, min: 0, max: 1),
                           CommandField("clip_level", "number", "Audio clips, 0 to 1.", required: false, min: 0, max: 1),
                           CommandField("master_level", "number", "The main output, everything together, 0 to 1.", required: false, min: 0, max: 1),
                           CommandField("duck_music_for_video", "boolean", "Lower the music while a video with sound plays.", required: false),
                           CommandField("channel_count", "integer", "How many channels Screens mixes on.", required: false, choices: nil, min: 2, max: 16),
                           CommandField("output_delay_ms", "number", "Hold the main output back this many milliseconds.", required: false, min: 0, max: 2000),
                           CommandField("listen_device_uid", "string", "Device for headphones at the desk, from list_audio_devices. Empty turns Listen off.", required: false),
                           CommandField("listen_level", "number", "Listen level, 0 to 1.", required: false, min: 0, max: 1),
                           CommandField("broadcast_audio", "boolean", "Send sound with the picture to NDI and SDI outputs.", required: false),
                           CommandField("broadcast_level", "number", "NDI and SDI sound level, 0 to 1.", required: false, min: 0, max: 1),
                           CommandField("broadcast_delay_ms", "number", "Hold NDI and SDI sound back this many milliseconds.", required: false, min: 0, max: 2000)],
                          result: audioRoutingResult, draftEdit: true) { state, args in
            var routing = state.session.showSetup.audio
            if let uid = args.optionalString("output_device_uid"), uid != routing.outputDeviceUID {
                routing.outputDeviceUID = uid
                routing.outputDeviceName = uid.isEmpty ? "" : (AudioDeviceNames.resolve(uid) ?? uid)
                routing.outputMap = nil
            }
            if let v = args.optionalNumber("music_level") { routing.musicLevel = v }
            if let v = args.optionalNumber("video_level") { routing.videoLevel = v }
            if let v = args.optionalNumber("clip_level") { routing.clipLevel = v }
            if let v = args.optionalNumber("master_level") { routing.masterLevel = v }
            if let v = args.optionalFlag("duck_music_for_video") { routing.duckMusicForVideo = v }
            if let count = args.optionalNumber("channel_count").map(Int.init) {
                guard AudioRouting.channelChoices.contains(count) else { throw StudioError("Choose 2, 4, 6, 8 or 16 channels.") }
                routing.channelCount = count
            }
            if let v = args.optionalNumber("output_delay_ms") { routing.outputDelayMS = v }
            if let uid = args.optionalString("listen_device_uid") {
                routing.listenDeviceUID = uid
                routing.listenDeviceName = uid.isEmpty ? "" : (AudioDeviceNames.resolve(uid) ?? uid)
            }
            if let v = args.optionalNumber("listen_level") { routing.listenLevel = v }
            if let v = args.optionalFlag("broadcast_audio") { routing.broadcastAudio = v }
            if let v = args.optionalNumber("broadcast_level") { routing.broadcastLevel = v }
            if let v = args.optionalNumber("broadcast_delay_ms") { routing.broadcastDelayMS = v }
            state.session.showSetup.audio = routing
            return ["routing": routing.record]
        },
        CommandDefinition("set_audio_output_routing", "Choose which Screens channel each channel of the main output device, or of the NDI and SDI sound, plays, as the routing grid in Settings › Audio does. Give a preset (auto sends channel 1 to 1, 2 to 2 and so on; clear silences every channel), one device_channel with its screens_channel, or a whole map.",
                          [CommandField("target", "string", "The main output or the NDI and SDI sound.", choices: ["main", "broadcast"]),
                           CommandField("preset", "string", "Start from automatic routing or from silence.", required: false, choices: ["auto", "clear"]),
                           CommandField("device_channel", "integer", "A device (or NDI and SDI) channel, from 1.", required: false, min: 1),
                           CommandField("screens_channel", "integer", "The Screens channel it plays, from 1, or 0 for none.", required: false, min: 0, max: 16),
                           CommandField("map", "array", "The Screens channel for every device channel in order, 0 for none.", required: false, items: ["type": "integer", "minimum": 0])],
                          result: audioRoutingResult, draftEdit: true) { state, args in
            var routing = state.session.showSetup.audio
            let main = args.string("target") == "main"
            let count = main ? max(2, AudioDeviceNames.outputChannels(routing.outputDeviceUID)) : max(2, routing.channelCount)
            var map = main ? routing.outputRoutes(deviceChannels: count) : routing.broadcastRoutes
            switch args.optionalString("preset") {
            case "auto": map = AudioRouting.routes(nil, count: count, screensChannels: routing.channelCount)
            case "clear": map = Array(repeating: 0, count: count)
            default: break
            }
            if let whole = args.raw["map"] as? [NSNumber] { map = whole.map(\.intValue) }
            if let channel = args.optionalNumber("device_channel").map(Int.init) {
                guard (1...count).contains(channel) else { throw StudioError("This output has \(count) channels. Choose one from 1 to \(count).") }
                while map.count < count { map.append(0) }
                map[channel - 1] = Int(args.number("screens_channel", default: 0))
            }
            guard map.allSatisfy({ (0...routing.channelCount).contains($0) }) else {
                throw StudioError("Screens mixes on \(routing.channelCount) channels. Choose channels from 1 to \(routing.channelCount), or 0 for none.")
            }
            let automatic = AudioRouting.routes(nil, count: count, screensChannels: routing.channelCount)
            let stored: [Int]? = args.optionalString("preset") == "auto" && args.raw["map"] == nil && args.raw["device_channel"] == nil ? nil : map
            if main { routing.outputMap = stored == automatic ? nil : stored } else { routing.broadcastMap = stored == automatic ? nil : stored }
            state.session.showSetup.audio = routing
            return ["routing": routing.record]
        }
    ]
}

extension AudioDeviceNames {
    /// How many output channels a sound device has. Empty asks about the Mac's default output. The Mac app sets it from Core Audio.
    nonisolated(unsafe) static var outputChannels: (String) -> Int = { _ in 2 }
}
