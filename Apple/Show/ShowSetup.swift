import Foundation

/// Everything a church sets up once and uses every week: timers, macros, messages, overlays, the logo,
/// stage and output settings, control mappings and the rest. It is saved with the session and is not part
/// of any one service, so a new service keeps the same macros and timers.
///
/// Each feature owns its own type in its own file. This struct only gathers them so they share one save,
/// one undo history and one validation pass.
struct ShowSetup: Codable, Equatable {
    var timers: [ShowTimer] = []
    var serviceTimes: [ServiceTime] = []
    /// Minutes a countdown to the next service keeps counting past the start before moving to the following one.
    var serviceGraceMinutes = 15.0
    var macros: [ShowMacro] = []
    var macroGroups: [ShowGroup] = []
    var messages: [MessageTemplate] = []
    var overlays: [OverlayDesign] = []
    var overlayGroups: [ShowGroup] = []
    var logo: MediaAsset?
    /// Shown by Clear to logo when no logo is chosen: the Screens app icon on black, made when the app starts.
    nonisolated(unsafe) static var defaultLogo: MediaAsset?
    var showMode = ShowModeProfile()
    var outputSettings: [String: OutputSettings] = [:]
    var canvases: [OutputCanvas] = []
    var mediaFolders: [MediaFolder] = []
    var mediaGroups: [ShowGroup] = []
    var musicPlaylists: [MusicPlaylist] = []
    var audio = AudioRouting()
    var inputs = InputSetup()
    var control = ControlSetup()
    var proPresenter = ProPresenterLink()
    var band = BandSyncSetup()
    var backups = BackupSettings()
    var serviceFolders: [ShowGroup] = []
    var library = LibrarySettings()
    var stage = StageSetup()
    var sectionsAndLabels = SectionsAndLabels()
    var streamSetups: [StreamSetup] = []
    var bible = BibleSetup()
    var director = DirectorSetup()
    /// The other computers' own settings, by computer ID, so they can be set up from here. See ComputerSetups.
    var computers: [String: ComputerSetups.Setup] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey {
        case timers, serviceTimes, serviceGraceMinutes, macros, macroGroups, messages, overlays, overlayGroups, logo, showMode
        case outputSettings, canvases, mediaFolders, mediaGroups, musicPlaylists, audio, inputs, control, proPresenter, band, backups
        case serviceFolders, library, stage, sectionsAndLabels, streamSetups, bible, director, computers
    }

    /// A value a newer or older copy of Screens wrote that this one cannot read falls back to its default
    /// instead of losing the whole setup.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        timers = read(.timers, [])
        serviceTimes = read(.serviceTimes, [])
        serviceGraceMinutes = read(.serviceGraceMinutes, 15)
        macros = read(.macros, [])
        macroGroups = read(.macroGroups, [])
        messages = read(.messages, [])
        overlays = read(.overlays, [])
        overlayGroups = read(.overlayGroups, [])
        logo = read(.logo, nil)
        showMode = read(.showMode, ShowModeProfile())
        outputSettings = read(.outputSettings, [:])
        canvases = read(.canvases, [])
        mediaFolders = read(.mediaFolders, [])
        mediaGroups = read(.mediaGroups, [])
        musicPlaylists = read(.musicPlaylists, [])
        audio = read(.audio, AudioRouting())
        inputs = read(.inputs, InputSetup())
        control = read(.control, ControlSetup())
        proPresenter = read(.proPresenter, ProPresenterLink())
        band = read(.band, BandSyncSetup())
        backups = read(.backups, BackupSettings())
        serviceFolders = read(.serviceFolders, [])
        library = read(.library, LibrarySettings())
        stage = read(.stage, StageSetup())
        sectionsAndLabels = read(.sectionsAndLabels, SectionsAndLabels())
        streamSetups = read(.streamSetups, [])
        bible = read(.bible, BibleSetup())
        director = read(.director, DirectorSetup())
        computers = read(.computers, [:])
        // Voice Follow was a switch of its own before the Director button covered it.
        if !values.contains(.director) { director.enabled = band.vocalEnabled }
    }

    func validate() throws {
        func unique<T>(_ items: [T], _ id: KeyPath<T, String>, _ what: String) throws {
            var seen = Set<String>()
            for item in items {
                let value = item[keyPath: id]
                guard !value.trimmingCharacters(in: .whitespaces).isEmpty, seen.insert(value).inserted else {
                    throw StudioError("Each \(what) needs its own ID.")
                }
            }
        }
        try unique(timers, \.id, "timer")
        try unique(serviceTimes, \.id, "service time")
        try unique(macros, \.id, "macro")
        try unique(messages, \.id, "message")
        try unique(overlays, \.id, "overlay")
        try unique(canvases, \.id, "canvas")
        try unique(musicPlaylists, \.id, "music playlist")
        try unique(control.mappings, \.id, "control mapping")
        try unique(inputs.videoInputs, \.id, "video input")
        try unique(inputs.audioInputs, \.id, "audio input")
        try unique(sectionsAndLabels.sections, \.id, "saved section")
        try unique(sectionsAndLabels.labels, \.id, "saved label")
        try unique(streamSetups, \.id, "stream setup")
        try timers.forEach { try $0.validate() }
        try serviceTimes.forEach { try $0.validate() }
        try macros.forEach { try $0.validate() }
        try messages.forEach { try $0.validate() }
        try overlays.forEach { try $0.validate() }
        guard (0...240).contains(serviceGraceMinutes) else { throw StudioError("Service grace must be 0 to 240 minutes.") }
    }
}

/// What is happening right now in the show: running timers, the current moment of the service and test
/// patterns. Like what is live on a display, none of it is restored when Screens relaunches.
struct ShowLive: Codable, Equatable {
    var timers: [String: TimerRun] = [:]
    /// The macro marked as a moment of the service (Worship, Sermon) that ran last.
    var momentMacroID: String?
    var testPatterns: [String: TestPattern] = [:]
}

/// A named, ordered set of macros, overlays, media or services. An item can belong to several.
struct ShowGroup: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var itemIDs: [String] = []

    var record: JSONRecord { ["id": id, "name": name, "item_ids": itemIDs] }

    static let schema = CommandField.structure([
        CommandField("id", "string", "Group ID. Omit for a new group.", required: false), CommandField("name", "string", "Group name."),
        CommandField("item_ids", "array", "Items in the group, in order.", items: ["type": "string"])
    ])
}

extension StudioSession {
    var showSetup: ShowSetup {
        get { show ?? ShowSetup() }
        set { show = newValue }
    }

    var live: ShowLive {
        get { showLive ?? ShowLive() }
        set { showLive = newValue }
    }
}

/// Any JSON value, kept exactly so a stored command call can be replayed with the same inputs.
enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(_ raw: Any?) {
        switch raw {
        case nil, is NSNull: self = .null
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): self = .bool(number.boolValue)
        case let number as NSNumber: self = .number(number.doubleValue)
        case let text as String: self = .string(text)
        case let list as [Any]: self = .array(list.map(JSONValue.init))
        case let record as [String: Any]: self = .object(record.mapValues(JSONValue.init))
        default: self = .null
        }
    }

    var raw: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value.rounded() == value && abs(value) < 1e15 ? NSNumber(value: Int(value)) : NSNumber(value: value)
        case .string(let value): return value
        case .array(let values): return values.map(\.raw)
        case .object(let values): return values.mapValues(\.raw)
        }
    }

    var record: JSONRecord { (raw as? JSONRecord) ?? [:] }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let text = try? value.decode(String.self) { self = .string(text) }
        else if let list = try? value.decode([JSONValue].self) { self = .array(list) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let flag): try value.encode(flag)
        case .number(let number): try value.encode(number)
        case .string(let text): try value.encode(text)
        case .array(let list): try value.encode(list)
        case .object(let record): try value.encode(record)
        }
    }
}

extension CommandValues {
    func strings(_ key: String) -> [String]? { raw[key] as? [String] }
    func optionalString(_ key: String) -> String? { raw[key] as? String }
    func optionalNumber(_ key: String) -> Double? { (raw[key] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue } }
    func optionalFlag(_ key: String) -> Bool? { raw[key] as? Bool }
    func has(_ key: String) -> Bool { raw[key] != nil }
}

extension Array where Element: Identifiable, Element.ID == String {
    func index(of id: String, _ what: String) throws -> Int {
        guard let index = firstIndex(where: { $0.id == id }) else { throw StudioError("\(what) not found: \(id).") }
        return index
    }
}

/// Every show command. Each feature adds its own list.
enum ShowCommands {
    static var all: [CommandDefinition] {
        timerCommands + macroCommands + messageCommands + overlayCommands + logoCommands + showModeCommands
            + outputSettingsCommands + canvasCommands + stageCommands + lowerThirdCommands + songCommands + musicCommands + mediaLibraryCommands
            + controlSettingsCommands + bandSettingsCommands + backupSettingsCommands + serviceFolderCommands + inputCommands + audioOutputCommands
            + sectionsAndLabelsCommands + flowCommands + timelineCommands + timecodeCommands + streamSetupCommands + bibleCommands + directorCommands + computerSetupCommands
    }

    /// Reads a list of ShowAction records from a command argument.
    static func actions(_ value: Any?) throws -> [ShowAction] {
        guard let records = value as? [JSONRecord] else { throw StudioError("Give actions as a list of {command, arguments} objects.") }
        return try records.map(ShowAction.parse)
    }

    static func groups(_ value: Any?, _ what: String) throws -> [ShowGroup] {
        guard let records = value as? [JSONRecord] else { throw StudioError("Give \(what) groups as a list.") }
        return try records.map { record in
            let name = (record["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            try StudioValidation.name(name, "Group name")
            return ShowGroup(id: record["id"] as? String ?? UUID().uuidString, name: name, itemIDs: record["item_ids"] as? [String] ?? [])
        }
    }
}
