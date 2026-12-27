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

/// Settings for Director. Each computer keeps its own, like its sound inputs, so two computers in one workspace never
/// both direct. The microphones it hears are Voice Follow's, in BandSyncSetup.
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

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, scope, waitSeconds, handSigns, handSignsInput, personX, personY }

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
    }

    var record: JSONRecord {
        var result: JSONRecord = ["enabled": enabled, "follows": scope.rawValue, "wait_seconds": waitSeconds, "hand_signs": handSigns, "hand_signs_input": handSignsInput]
        result["person_x"] = personX
        result["person_y"] = personY
        return result
    }
}

extension ShowCommands {
    static let directorCommands: [CommandDefinition] = [
        CommandDefinition("set_director", "Change Director's settings: whether it is on, how far it goes by itself, how long a suggested slide waits, and hand signs. get_director reads them with what it is hearing. set_band_sync chooses the microphones (vocal_device_uid and vocal_channels), and set_director_ai the AI that understands them. Each computer keeps its own.", [
            CommandField("enabled", "boolean", "Turn Director on. It listens whenever it is on.", required: false),
            CommandField("follows", "string", "item stays on the service item that is up, and shows Scripture when someone turns to it; service also goes to the next items by itself.", required: false, choices: DirectorScope.allCases.map(\.rawValue)),
            CommandField("wait_seconds", "number", "When it isn't sure it suggests a slide, and waits this long before deciding by itself.", required: false, min: 2, max: 30),
            CommandField("hand_signs", "boolean", "Watch a camera while a song is up: a circling hand repeats the section, and tapping the top of the head goes back to its first slide.", required: false),
            CommandField("hand_signs_input", "string", "Camera or video input ID to watch, from the show's video inputs.", required: false),
            CommandField("person_x", "number", "Watch the person standing here across the picture, 0 to 1. Without it Director finds the person by itself.", required: false, min: 0, max: 1),
            CommandField("person_y", "number", "Where they are down the picture, 0 to 1.", required: false, min: 0, max: 1),
            CommandField("find_person", "boolean", "Forget the person chosen and find one automatically.", required: false)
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
            state.session.showSetup.director = setup
            return ["director": setup.record]
        }
    ]
}
