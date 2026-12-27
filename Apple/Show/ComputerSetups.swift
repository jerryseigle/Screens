import Foundation

/// Every computer's own equipment settings, such as its microphones, sound, inputs and Director, kept with the workspace
/// so any of them can be set up from anywhere, on or off. Each computer uses only its own, so setting up the church's Mac
/// from home never changes the one at home.
///
/// A computer reports its settings and devices when it opens the workspace. Until it has, nobody knows what it holds, so a
/// command for it waits in the workspace and that computer runs it itself when it opens Screens.
enum ComputerSetups {
    /// One computer's settings by their name in ShowSetup, with `devices`, `waiting` and nothing secret: passwords, keys
    /// and permissions never leave a computer.
    typealias Setup = [String: JSONValue]
    struct Computer: Equatable { var id: String; var name: String }

    /// The settings that belong to one computer. Its folders, and when it last made a backup, are nobody else's business.
    static let fields = ["audio", "inputs", "control", "proPresenter", "band", "backups", "outputSettings", "director"]
    /// The sound devices and cameras a computer has, which only it can report.
    static let devices = "devices"
    /// Commands for a computer that hasn't reported yet.
    static let waiting = "waiting"

    /// The computers signed in to the organization, and this one's ID. The app and Screens Cloud fill them in.
    nonisolated(unsafe) static var known: [Computer] = []
    nonisolated(unsafe) static var thisComputer: String?
    /// The open workspace is in the cloud, so what is set here for another computer reaches it.
    nonisolated(unsafe) static var travels = true
    /// This computer's sound devices and cameras, for the others to choose from.
    nonisolated(unsafe) static var devicesHere: JSONRecord = ["audio": [JSONRecord](), "cameras": [JSONRecord]()]

    static func name(_ id: String) -> String { known.first { $0.id == id }?.name ?? id }

    // MARK: Reading and writing one computer's settings

    /// The settings in a ShowSetup that belong to one computer. Music is the workspace's, though it sits among them.
    static func own(of show: ShowSetup) throws -> JSONRecord {
        var show = show
        show.audio.tracks = []
        guard let all = try JSONSerialization.jsonObject(with: JSONEncoder().encode(show)) as? JSONRecord else { throw StudioError("The settings could not be read.") }
        return all.filter { fields.contains($0.key) }
    }

    /// The same workspace as another computer has it: everything shared, with that computer's own settings.
    static func show(_ show: ShowSetup, on id: String) throws -> ShowSetup {
        var fresh = ShowSetup()
        guard var all = try JSONSerialization.jsonObject(with: JSONEncoder().encode(show)) as? JSONRecord,
              let blank = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as? JSONRecord else { throw StudioError("The settings could not be read.") }
        let theirs = show.computers[id] ?? [:]
        for field in fields { all[field] = theirs[field]?.raw ?? blank[field] }
        fresh = try JSONDecoder().decode(ShowSetup.self, from: JSONSerialization.data(withJSONObject: all))
        fresh.audio.tracks = show.audio.tracks
        return fresh
    }

    static func hasReported(_ id: String, in show: ShowSetup) -> Bool { show.computers[id]?[devices] != nil }

    static func calls(_ value: JSONValue?) -> [JSONRecord] { (value?.raw as? [JSONRecord]) ?? [] }

    // MARK: Changing them

    /// A command that only changes settings, run for one computer.
    static func command(_ name: String) throws -> CommandDefinition {
        guard name != "set_up_computer", let command = PresentationCommands.named[name], command.draftEdit else {
            throw StudioError("\(name) can't set up another computer. Use a command that changes settings, such as set_director or set_band_sync.")
        }
        return command
    }

    /// Runs a command on the settings of one computer, which must be the only thing it changes.
    private static func run(_ command: CommandDefinition, _ values: CommandValues, on id: String, _ state: CommandState) throws -> (show: ShowSetup, result: JSONRecord) {
        var there = state
        there.session.showSetup = try show(state.session.showSetup, on: id)
        let started = there.session
        let result = try command.handle(&there, values)
        var rest = there.session
        rest.showSetup = try show(there.session.showSetup, on: id)
        guard rest == started else { throw StudioError("\(command.name) changes something every computer shares. Run it by itself instead.") }
        try there.session.showSetup.validate()
        return (there.session.showSetup, result)
    }

    static func setUp(_ id: String, _ name: String, _ args: JSONRecord, in state: inout CommandState) throws -> JSONRecord {
        let command = try command(name), values = try command.validate(args)
        if id == thisComputer { return ["applied": true, "result": try command.handle(&state, values)] }
        guard travels else { throw StudioError("This workspace is only on this computer, so \(self.name(id)) would never get it. Open the cloud workspace that computer uses first.") }
        let shared = state.session.showSetup
        guard known.contains(where: { $0.id == id }) || shared.computers[id] != nil else {
            throw StudioError("Choose a computer from get_computer_setups." + (known.isEmpty ? " None has signed in to Screens Cloud yet." : ""))
        }
        guard hasReported(id, in: shared) else {
            // Something made here would get another ID there, and nothing could be chosen by it.
            guard !name.hasPrefix("create_") else {
                throw StudioError("\(self.name(id)) hasn't opened this workspace in this version of Screens yet, so \(name) has to wait until it has. Director, its microphones and other settings can be changed now.")
            }
            let waiting = calls(shared.computers[id]?[Self.waiting])
            var trial = state
            trial.session.showSetup = shared
            // Tried on the settings a new computer has, so a mistake is found now rather than there.
            let result = try run(command, values, on: id, trial).result
            var next = waiting
            next.append(["command": name, "arguments": args])
            state.session.showSetup.computers[id, default: [:]][Self.waiting] = JSONValue(next)
            return ["applied": false, "result": result]
        }
        let (there, result) = try run(command, values, on: id, state)
        for (field, value) in try own(of: there) { state.session.showSetup.computers[id, default: [:]][field] = JSONValue(value) }
        return ["applied": true, "result": result]
    }

    /// Runs what waited for this computer. One that no longer fits is passed over, and the rest still count.
    static func runWaiting(_ calls: [JSONRecord], in session: inout StudioSession) {
        for call in calls {
            guard let name = call["command"] as? String, let command = try? command(name), let values = try? command.validate(call["arguments"] as? JSONRecord ?? [:]) else { continue }
            var next = CommandState(session: session)
            guard (try? command.handle(&next, values)) != nil, (try? next.session.showSetup.validate()) != nil else { continue }
            session = next.session
        }
    }

    // MARK: What a chatbot reads

    static func record(_ id: String, in show: ShowSetup, whole: Bool) throws -> JSONRecord {
        let here = id == thisComputer, reported = here || hasReported(id, in: show)
        let waiting = here ? [] : calls(show.computers[id]?[Self.waiting])
        var result: JSONRecord = ["computer_id": id, "name": name(id), "this_computer": here, "reported": reported, "waiting": waiting]
        guard whole else { return result }
        var theirs = here ? show : try self.show(show, on: id)
        if !waiting.isEmpty {
            var session = StudioSession.sample
            session.showSetup = theirs
            runWaiting(waiting, in: &session)
            theirs = session.showSetup
        }
        result["director"] = theirs.director.record
        result["band"] = theirs.band.record
        result["audio"] = theirs.audio.record
        result["video_inputs"] = theirs.inputs.videoInputs.map(\.record)
        result["audio_inputs"] = theirs.inputs.audioInputs.map(\.record)
        result["control"] = theirs.control.record
        result["propresenter"] = theirs.proPresenter.record
        result["backups"] = theirs.backups.record
        result["output_settings"] = theirs.outputSettings.mapValues(\.record)
        let has = here ? devicesHere : show.computers[id]?[devices]?.raw as? JSONRecord ?? [:]
        result["audio_devices"] = has["audio"] ?? [JSONRecord]()
        result["cameras"] = has["cameras"] ?? [JSONRecord]()
        return result
    }
}

extension ShowCommands {
    static let computerSetupCommands: [CommandDefinition] = [
        CommandDefinition("get_computer_setups", "List the computers signed in to the organization and what each has of its own: Director and its microphones, sound, video and audio inputs, MIDI and network control, backups and output settings. Name one to read all of its settings its sound devices and its cameras. set_up_computer changes them, whether that computer is on or off.",
                          [CommandField("computer_id", "string", "Read all of this computer's settings.", required: false)],
                          result: CommandField.structure([CommandField("computers", "array", "Each computer's computer_id, name and this_computer. reported is false until it has opened this workspace in this version of Screens; what is changed before then is in waiting, and that computer does it when it opens. With computer_id also its settings, audio_devices with the uid set_band_sync and the others take, and cameras with the source_id create_video_input takes.", items: ["type": "object"])]),
                          readOnly: true) { state, args in
            let show = state.session.showSetup, wanted = args.optionalString("computer_id")
            var ids = ComputerSetups.known.map(\.id)
            if let here = ComputerSetups.thisComputer, !ids.contains(here) { ids.insert(here, at: 0) }
            ids += show.computers.keys.sorted().filter { !ids.contains($0) }
            if let wanted {
                guard ids.contains(wanted) else { throw StudioError("Computer not found: \(wanted).") }
                ids = [wanted]
            }
            return ["computers": try ids.map { try ComputerSetups.record($0, in: show, whole: wanted != nil) }]
        },
        CommandDefinition("set_up_computer", "Change one computer's own settings from anywhere, whether it is on or off, by running a settings command for it: set_director and set_band_sync for Director and its microphones, set_audio_routing, the video and audio input commands, MIDI and network control, backups and the rest that each computer keeps for itself. It takes effect there when that computer next has this workspace open and the internet. Passwords, AI keys and permissions are only ever given on the computer itself.",
                          [CommandField("computer_id", "string", "A computer from get_computer_setups."),
                           CommandField("command", "string", "The settings command to run for it, such as set_director."),
                           CommandField("arguments", "object", "That command's inputs.", required: false)],
                          result: CommandField.structure([CommandField("applied", "boolean", "True once its settings are changed in the workspace. False means that computer hasn't reported its settings yet, and makes the change itself when it opens this workspace."),
                                                          CommandField("result", "object", "What the command answered.")]), draftEdit: true) { state, args in
            try ComputerSetups.setUp(args.string("computer_id"), args.string("command"), args.raw["arguments"] as? JSONRecord ?? [:], in: &state)
        }
    ]
}
