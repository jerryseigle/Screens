import Foundation

/// How far Director goes by itself.
enum DirectorScope: String, Codable, CaseIterable {
    case item, service

    var title: String {
        switch self {
        case .item: "Only this service item"
        case .service: "The full service"
        }
    }

    var detail: String {
        switch self {
        case .item: "It follows the song, reading or sermon that is up, and shows Scripture when someone turns to it. You start the next item."
        case .service: "It also goes to the next song, reading or sermon when the service does."
        }
    }
}

/// A choice earlier versions had between the rules and an AI. Director now always works with both together, so it is only
/// read, to keep a workspace those versions still use as they left it.
enum DirectorThinking: String, Codable, CaseIterable { case superFast = "super_fast", autonomous }

/// Settings for Director. Each computer has its own, like its sound inputs, so two computers in one workspace never both
/// direct, and any computer's can be set from anywhere (ComputerSetups). The microphones it hears are Voice Follow's, in
/// BandSyncSetup.
struct DirectorSetup: Codable, Equatable {
    /// The Director button. It listens whenever it is on.
    var enabled = false
    var scope = DirectorScope.item
    /// Seconds a suggestion waits for the operator before Director decides it by itself.
    var waitSeconds = 6.0
    /// Watch a camera for a circling hand (repeat the section) and a tap on the head (back to its first slide).
    var handSigns = false
    var handSignsInput = ""
    /// Someone the operator clicked in the picture, from 0 to 1 across and down. Nil finds the person by itself.
    var personX: Double?
    var personY: Double?
    /// AI Engine: which AI. Nil until someone chooses.
    var thinking: DirectorThinking?
    var ai: String?
    /// Which engine hears the words. Nil until someone chooses.
    var soundEngine: String?
    /// Write down what it hears and does, in a file on that computer, to find out why it got something wrong. Only versions
    /// for testing do.
    var keepsLog = false
    /// Every sound engine that is ready hears the same microphones, and the log scores them. Only versions for testing do.
    var comparesEngines = false

    /// The names set_director_ai and set_sound_engine use too.
    static let ais = ["automatic", "chatgpt", "on_device", "anthropic", "openai", "gemini", "grok", "local"]
    static let soundEngines = ["elevenlabs", "nemotron", "apple", "automatic", "live", "classic"]
    /// Earlier versions had a choice for each of Apple's two engines. Now Screens picks between them.
    static func soundEngine(_ saved: String?) -> String { saved == "live" || saved == "classic" ? "apple" : saved ?? "automatic" }

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, scope, waitSeconds, handSigns, handSignsInput, personX, personY, thinking, ai, soundEngine, keepsLog, comparesEngines }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = read(.enabled, false)
        scope = read(.scope, .item)
        waitSeconds = read(.waitSeconds, 6)
        handSigns = read(.handSigns, false)
        handSignsInput = read(.handSignsInput, "")
        personX = read(.personX, nil)
        personY = read(.personY, nil)
        thinking = read(.thinking, nil)
        ai = read(.ai, nil)
        soundEngine = read(.soundEngine, nil)
        keepsLog = read(.keepsLog, false)
        comparesEngines = read(.comparesEngines, false)
    }

    var record: JSONRecord {
        var result: JSONRecord = ["enabled": enabled, "follows": scope.rawValue, "wait_seconds": waitSeconds, "hand_signs": handSigns, "hand_signs_input": handSignsInput, "keep_log": keepsLog, "compare_engines": comparesEngines]
        result["person_x"] = personX
        result["person_y"] = personY
        result["ai"] = ai
        result["sound_engine"] = soundEngine
        return result
    }
}

extension ShowCommands {
    static let directorCommands: [CommandDefinition] = [
        CommandDefinition("set_director", "Change Director's settings: whether it is on, how far it goes by itself, how long a suggested slide waits, and hand signs. get_director reads them with what it is hearing. set_band_sync chooses the microphones (vocal_device_uid and vocal_channels), and ai and sound_engine are its AI Engine and Sound Engine. Each computer has its own settings; set_up_computer runs this for another computer, on or off.", [
            CommandField("enabled", "boolean", "Turn Director on. It listens whenever it is on.", required: false),
            CommandField("follows", "string", "item stays on the service item that is up, and shows Scripture when someone turns to it; service also goes to the next items by itself.", required: false, choices: DirectorScope.allCases.map(\.rawValue)),
            CommandField("wait_seconds", "number", "When it isn't sure it suggests a slide, and waits this long before deciding by itself.", required: false, min: 2, max: 30),
            CommandField("hand_signs", "boolean", "Watch a camera while a song is up: a circling hand repeats the section, and tapping the top of the head goes back to its first slide.", required: false),
            CommandField("hand_signs_input", "string", "Camera or video input ID to watch, from the show's video inputs.", required: false),
            CommandField("person_x", "number", "Watch the person standing here across the picture, 0 to 1. Without it Director finds the person by itself.", required: false, min: 0, max: 1),
            CommandField("person_y", "number", "Where they are down the picture, 0 to 1.", required: false, min: 0, max: 1),
            CommandField("find_person", "boolean", "Forget the person chosen and find one automatically.", required: false),
            CommandField("thinking", "string", "Not used any more. Director always works with its rules and an AI together.", required: false, choices: DirectorThinking.allCases.map(\.rawValue)),
            CommandField("ai", "string", "The AI that works with its rules. automatic uses the computer's own, and the one Ask AI uses where there is none. The others need their sign-in or key on that computer.", required: false, choices: DirectorSetup.ais),
            CommandField("sound_engine", "string", "Sound Engine, which turns voices into words on that computer. elevenlabs is ElevenLabs, which hears over the internet, needs a key on that computer (set_sound_engine_key) and is only in betas and test versions. nemotron is NVIDIA, the most accurate of those that run on the computer, which needs a Mac with an M processor. apple needs no NVIDIA download. automatic is the one recommended for that computer, and live and classic are earlier names for apple. While Director is on, that computer downloads what it needs by itself.", required: false, choices: DirectorSetup.soundEngines),
            CommandField("compare_engines", "boolean", "Let ElevenLabs, NVIDIA Nemotron and Apple Fast hear the same microphones, whichever of them are ready, to find out which is most accurate and fastest. The one sound_engine chooses runs the slides and the others only listen. ElevenLabs charges for the time it listens. get_engine_comparison reads the scores, and keep_log writes them down. Only betas and test versions do it.", required: false),
            CommandField("keep_log", "boolean", "Write the words it hears and what it does to a file for each day, on that computer only. The last ten days are kept. Only betas and test versions write it. get_director_log reads this session's.", required: false)
        ], result: CommandField.structure([CommandField("director", "object", "Director's settings.")]), draftEdit: true) { state, args in
            var setup = state.session.showSetup.director
            if let v = args.optionalFlag("enabled") {
                setup.enabled = v
                // Voice Follow's own switch, from before Director had one, stays the same as Director's.
                state.session.showSetup.band.vocalEnabled = v
            }
            if let v = args.optionalString("follows").flatMap(DirectorScope.init(rawValue:)) { setup.scope = v }
            if let v = args.optionalNumber("wait_seconds") {
                guard (2...30).contains(v) else { throw StudioError("Use 2 to 30 seconds.") }
                setup.waitSeconds = v
            }
            if let v = args.optionalFlag("hand_signs") { setup.handSigns = v }
            if let v = args.optionalString("hand_signs_input") {
                if v != setup.handSignsInput { setup.personX = nil; setup.personY = nil }
                setup.handSignsInput = v
            }
            if args.optionalFlag("find_person") == true { setup.personX = nil; setup.personY = nil }
            if let v = args.optionalNumber("person_x") { setup.personX = v }
            if let v = args.optionalNumber("person_y") { setup.personY = v }
            if let v = args.optionalString("thinking").flatMap(DirectorThinking.init(rawValue:)) { setup.thinking = v }
            if let v = args.optionalString("ai") { setup.ai = v }
            if let v = args.optionalFlag("keep_log") { setup.keepsLog = v }
            if let v = args.optionalFlag("compare_engines") { setup.comparesEngines = v }
            if let v = args.optionalString("sound_engine") { setup.soundEngine = DirectorSetup.soundEngine(v) }
            state.session.showSetup.director = setup
            return ["director": setup.record]
        }
    ]
}
