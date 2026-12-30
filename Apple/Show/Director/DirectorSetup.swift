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
    /// Director isn't on screen anywhere for now, because it isn't good enough yet (Jerry, December 29, 2026). Nothing was
    /// taken out: every command works, so a chatbot can turn it on and set it up. True shows it in all its places again.
    static let isOnScreen = false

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
    /// The Premium switch: the best sound engine and AI together (DirectorPremium). Only a person changes it. The two
    /// engines below stay as they were chosen, for when it is off or can't work.
    var premium = false
    /// AI Engine: which AI. Nil until someone chooses.
    var thinking: DirectorThinking?
    var ai: String?
    /// Which engine hears the words. Nil until someone chooses.
    var soundEngine: String?
    /// Write down what it hears and does, in a file on that computer, to find out why it got something wrong. Only versions
    /// for testing do.
    var keepsLog = false
    /// Written since Director left the screen. What an earlier version had on is off once, so no computer goes on listening
    /// with no switch in sight to turn it off.
    private(set) var isOffScreen = true

    /// The names set_director_ai and set_sound_engine use too.
    static let ais = ["automatic", "chatgpt", "on_device", "anthropic", "openai", "gemini", "grok", "local"]
    static let soundEngines = ["nemotron", "apple", "automatic", "live", "classic"]
    /// Earlier versions had a choice for each of Apple's two engines. Now Screens picks between them.
    static func soundEngine(_ saved: String?) -> String { saved == "live" || saved == "classic" ? "apple" : saved.flatMap { soundEngines.contains($0) ? $0 : nil } ?? "automatic" }

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, scope, waitSeconds, handSigns, handSignsInput, personX, personY, premium, thinking, ai, soundEngine, keepsLog, isOffScreen }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = read(.enabled, false) && read(.isOffScreen, false)
        scope = read(.scope, .item)
        waitSeconds = read(.waitSeconds, 6)
        handSigns = read(.handSigns, false)
        handSignsInput = read(.handSignsInput, "")
        personX = read(.personX, nil)
        personY = read(.personY, nil)
        thinking = read(.thinking, nil)
        ai = read(.ai, nil)
        soundEngine = read(.soundEngine, nil)
        // Test versions had Premium's sound engine as a choice of its own, before the switch.
        premium = read(.premium, soundEngine == "elevenlabs")
        if soundEngine == "elevenlabs" { soundEngine = nil }
        keepsLog = read(.keepsLog, false)
    }

    var record: JSONRecord {
        var result: JSONRecord = ["enabled": enabled, "follows": scope.rawValue, "wait_seconds": waitSeconds, "hand_signs": handSigns, "hand_signs_input": handSignsInput, "premium": premium, "keep_log": keepsLog]
        result["person_x"] = personX
        result["person_y"] = personY
        result["ai"] = ai
        result["sound_engine"] = soundEngine
        return result
    }
}

extension ShowCommands {
    static let directorCommands: [CommandDefinition] = [
        CommandDefinition("set_director", "Change Director's settings: whether it is on, how far it goes by itself, how long a suggested slide waits, and hand signs. get_director reads them with what it is hearing. set_band_sync chooses the microphones (vocal_device_uid and vocal_channels, with background_channels and control_channels), and ai and sound_engine are its AI Engine and Sound Engine, which premium takes the place of while it is on. Each computer has its own settings; set_up_computer runs this for another computer, on or off.", [
            CommandField("enabled", "boolean", "Turn Director on. It listens whenever it is on.", required: false),
            CommandField("follows", "string", "item stays on the service item that is up, and shows Scripture when someone turns to it; service also goes to the next items by itself.", required: false, choices: DirectorScope.allCases.map(\.rawValue)),
            CommandField("wait_seconds", "number", "When it isn't sure it suggests a slide, and waits this long before deciding by itself.", required: false, min: 2, max: 30),
            CommandField("hand_signs", "boolean", "Watch a camera while a song is up: a circling hand repeats the section, and tapping the top of the head goes back to its first slide.", required: false),
            CommandField("hand_signs_input", "string", "Camera or video input ID to watch, from the show's video inputs.", required: false),
            CommandField("person_x", "number", "Watch the person standing here across the picture, 0 to 1. Without it Director finds the person by itself.", required: false, min: 0, max: 1),
            CommandField("person_y", "number", "Where they are down the picture, 0 to 1.", required: false, min: 0, max: 1),
            CommandField("find_person", "boolean", "Forget the person chosen and find one automatically.", required: false),
            CommandField("premium", "boolean", "Use Premium: the best sound engine and AI together, over the internet, with no keys to set up. It needs a plan, hours or a free test of Screens Cloud's, which set_director_premium checks before turning it on and this doesn't. Without them, or without internet, Director uses ai and sound_engine.", required: false),
            CommandField("thinking", "string", "Not used any more. Director always works with its rules and an AI together.", required: false, choices: DirectorThinking.allCases.map(\.rawValue)),
            CommandField("ai", "string", "The AI that works with its rules. automatic uses the computer's own, and the one Ask AI uses where there is none. The others need their sign-in or key on that computer.", required: false, choices: DirectorSetup.ais),
            CommandField("sound_engine", "string", "Sound Engine, which turns voices into words. nemotron is NVIDIA, the most accurate of the free ones, which needs a Mac with an M processor. apple needs no NVIDIA download. Both run on that computer. automatic is the one recommended for that computer, and live and classic are earlier names for apple. While Director is on, that computer downloads what it needs by itself.", required: false, choices: DirectorSetup.soundEngines),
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
            if let v = args.optionalFlag("premium") { setup.premium = v }
            if let v = args.optionalString("ai") { setup.ai = v }
            if let v = args.optionalFlag("keep_log") { setup.keepsLog = v }
            if let v = args.optionalString("sound_engine") { setup.soundEngine = DirectorSetup.soundEngine(v) }
            state.session.showSetup.director = setup
            return ["director": setup.record]
        }
    ]
}
