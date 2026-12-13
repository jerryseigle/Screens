import CoreMIDI
import Foundation

/// MIDI in and out: mappings, the MIDI note map, section markers and MIDI clock from playback apps, and
/// messages sent to other equipment.
@MainActor
final class MIDIControl: ObservableObject {
    static let shared = MIDIControl()

    struct Endpoint: Identifiable, Equatable { let id: MIDIUniqueID; let name: String; let ref: MIDIEndpointRef }

    @Published private(set) var sources: [Endpoint] = []
    @Published private(set) var destinations: [Endpoint] = []
    @Published private(set) var issue: String?
    /// Beats per minute from MIDI clock, when a source sends it.
    @Published private(set) var tempo: Double?

    private var client = MIDIClientRef()
    private var input = MIDIPortRef()
    private var output = MIDIPortRef()
    private var connected = Set<MIDIEndpointRef>()
    private var clockTicks: [Date] = []
    private weak var store: StudioStore?
    /// Which service, presentation, music playlist, overlay group and macro group the note map's Select notes chose.
    private var selected = (service: 0, item: 0, music: 0, overlays: 0, macros: 0)

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeTool(name: "list_midi_devices", description: "List MIDI sources Screens can listen to and destinations it can send to, with which sources it is listening to now.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("sources", "array", "MIDI inputs.", items: ["type": "object"]),
                                    CommandField("destinations", "array", "MIDI outputs.", items: ["type": "object"]),
                                    CommandField("listening", "boolean", "MIDI control is on."),
                                    CommandField("tempo", "number", "Beats per minute from MIDI clock.", required: false),
                                    CommandField("issue", "string", "Why MIDI is not working.", required: false)
                                 ]), readOnly: true) { [self, weak store] _ in
            refresh()
            var result: JSONRecord = ["sources": sources.map { ["name": $0.name, "listening": connected.contains($0.ref)] },
                                      "destinations": destinations.map { ["name": $0.name] }, "listening": store?.showSetup.control.midiEnabled ?? false]
            result["tempo"] = tempo
            result["issue"] = issue
            return result
        }
        store.registerNativeTool(name: "send_midi", description: "Send a MIDI message to a MIDI destination, such as a lighting desk, mixer or playback rig.",
                                 inputs: CommandField.structure([
                                    CommandField("kind", "string", "note_on, note_off, control_change or program_change.", choices: ["note_on", "note_off", "control_change", "program_change"]),
                                    CommandField("channel", "integer", "Channel 1 to 16.", min: 1, max: 16),
                                    CommandField("number", "integer", "Note, controller or program, 0 to 127.", min: 0, max: 127),
                                    CommandField("value", "integer", "Velocity or controller value, 0 to 127. Defaults to 127.", required: false, min: 0, max: 127),
                                    CommandField("destination", "string", "Destination name from list_midi_devices. Defaults to the MIDI output in set_midi_settings, then the first destination.", required: false)
                                 ]), outputSchema: PresentationCommands.ack) { [self] args in
            try send(kind: args["kind"] as? String ?? "note_on", channel: (args["channel"] as? NSNumber)?.intValue ?? 1,
                     number: (args["number"] as? NSNumber)?.intValue ?? 0, value: (args["value"] as? NSNumber)?.intValue ?? 127,
                     destination: args["destination"] as? String)
            return ["ok": true]
        }
        store.registerNativeTool(name: "list_midi_note_functions", description: "List the MIDI note map's functions, each with its note and note name, and whether its velocity chooses the number of the thing it acts on.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("functions", "array", "Functions.", items: ["type": "object"])]),
                                 readOnly: true) { [weak store] _ in
            let map = store?.showSetup.control.noteMap ?? MIDINoteMap()
            return ["functions": MIDINoteMap.Function.allCases.map { function in
                var record: JSONRecord = ["id": function.rawValue, "title": function.title, "indexed": function.indexed]
                record["note"] = map.note(function) ?? -1
                record["note_name"] = map.note(function).map(MIDINoteMap.noteName) ?? "off"
                return record
            }]
        }
        let status = MIDIClientCreateWithBlock("Screens" as CFString, &client) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        guard status == noErr else { issue = "MIDI could not start (\(status))."; return }
        MIDIOutputPortCreate(client, "Screens out" as CFString, &output)
        MIDIInputPortCreateWithProtocol(client, "Screens in" as CFString, ._1_0, &input) { [weak self] list, source in
            let messages = Self.decode(list)
            let name = source.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "MIDI"
            Task { @MainActor in for message in messages { self?.handle(message, from: name) } }
        }
        refresh()
    }

    /// Connects to the sources the settings allow. Called when devices come and go and when settings change.
    func refresh() {
        func endpoints(_ count: Int, _ get: (Int) -> MIDIEndpointRef) -> [Endpoint] {
            (0..<count).compactMap { index in
                let ref = get(index)
                var name: Unmanaged<CFString>?
                MIDIObjectGetStringProperty(ref, kMIDIPropertyDisplayName, &name)
                var unique: MIDIUniqueID = 0
                MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &unique)
                return Endpoint(id: unique, name: (name?.takeRetainedValue() as String?) ?? "MIDI \(index + 1)", ref: ref)
            }
        }
        sources = endpoints(MIDIGetNumberOfSources(), MIDIGetSource)
        destinations = endpoints(MIDIGetNumberOfDestinations(), MIDIGetDestination)
        guard input != 0 else { return }
        let control = store?.showSetup.control ?? ControlSetup()
        let band = store?.showSetup.band ?? BandSyncSetup()
        var wanted = (control.midiEnabled || control.noteMap.enabled || band.midiSectionsEnabled)
            ? Set(sources.filter { control.midiSources.isEmpty || control.midiSources.contains($0.name) || $0.name == control.noteMap.source }.map(\.ref)) : []
        // MIDI Time Code listens to its own source, whatever MIDI control is set to.
        let timecode = store?.showSetup.inputs.timecode ?? TimecodeSetup()
        if timecode.enabled, timecode.source == .midi {
            wanted.formUnion(sources.filter { timecode.midiSource.isEmpty || $0.name == timecode.midiSource }.map(\.ref))
        }
        for ref in connected.subtracting(wanted) { MIDIPortDisconnectSource(input, ref) }
        for ref in wanted.subtracting(connected) {
            let name = sources.first { $0.ref == ref }?.name ?? "MIDI"
            MIDIPortConnectSource(input, ref, Unmanaged.passRetained(name as CFString).toOpaque())
        }
        connected = wanted
    }

    /// A MIDI message. A piece of a system exclusive message has status F0, its part (0 whole, 1 start, 2 middle,
    /// 3 end) in data1 and its bytes in bytes.
    struct Message { var status: UInt8; var data1: UInt8; var data2: UInt8; var bytes: [UInt8] = [] }

    /// Reads MIDI 1.0 messages from Universal MIDI Packets, stepping over each packet by its size so the second word
    /// of a system exclusive packet is never read as a message of its own.
    nonisolated static func decode(_ list: UnsafePointer<MIDIEventList>) -> [Message] {
        var result: [Message] = []
        for packet in list.unsafeSequence() {
            let words = Array(packet.words())
            var index = 0
            while index < words.count {
                let word = words[index]
                let type = Int(word >> 28)
                let size = [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4][type]
                defer { index += size }
                switch type {
                case 0x2:
                    result.append(Message(status: UInt8((word >> 16) & 0xFF), data1: UInt8((word >> 8) & 0x7F), data2: UInt8(word & 0x7F)))
                case 0x1:
                    result.append(Message(status: UInt8((word >> 16) & 0xFF), data1: UInt8((word >> 8) & 0x7F), data2: UInt8(word & 0x7F)))
                case 0x3 where index + 1 < words.count:
                    let count = min(6, Int((word >> 16) & 0xF))
                    let next = words[index + 1]
                    let all = [UInt8((word >> 8) & 0x7F), UInt8(word & 0x7F),
                               UInt8((next >> 24) & 0x7F), UInt8((next >> 16) & 0x7F), UInt8((next >> 8) & 0x7F), UInt8(next & 0x7F)]
                    result.append(Message(status: 0xF0, data1: UInt8((word >> 20) & 0xF), data2: 0, bytes: Array(all.prefix(count))))
                default: break
                }
            }
        }
        return result
    }

    private func handle(_ message: Message, from source: String) {
        guard let store else { return }
        if message.status == 0xF8 { clockTick(); return }
        if message.status == 0xF1 { TimecodeInput.shared.midiQuarterFrame(message.data1, from: source); return }
        if message.status == 0xF0 { TimecodeInput.shared.midiSystemExclusive(message.bytes, status: message.data1, from: source); return }
        guard message.status >= 0x80, message.status < 0xF0 else { return }
        let kind = message.status & 0xF0
        let channel = Int(message.status & 0x0F) + 1
        let control = store.showSetup.control
        var handled: String?
        // The note map and section markers act on note on (and program change for sections).
        if kind == 0x90, message.data2 > 0 {
            let map = control.noteMap
            if map.enabled, map.channel == channel, map.source.isEmpty || map.source == source, let function = map.function(for: Int(message.data1)) {
                handled = runNoteMap(function, number: Int(message.data2))
            }
        }
        let band = store.showSetup.band
        if band.midiSectionsEnabled, band.midiSectionsChannel == channel, (kind == 0x90 && message.data2 > 0) || kind == 0xC0 {
            if let section = band.midiSections[String(message.data1)] {
                BandFollowing.shared.sectionCall(section, source: "MIDI " + source)
                handled = (handled.map { $0 + ", " } ?? "") + "section " + section
            }
        }
        guard control.midiEnabled || handled != nil else { return }
        let trigger: ControlTrigger
        switch kind {
        case 0x90 where message.data2 > 0: trigger = ControlTrigger(kind: .midiNote, channel: channel, number: Int(message.data1), value: Int(message.data2))
        case 0x80, 0x90: trigger = ControlTrigger(kind: .midiNote, channel: channel, number: Int(message.data1), value: 0)
        case 0xB0: trigger = ControlTrigger(kind: .midiControl, channel: channel, number: Int(message.data1), value: Int(message.data2))
        case 0xC0: trigger = ControlTrigger(kind: .midiProgram, channel: channel, number: Int(message.data1))
        default: return
        }
        // A note off is only reported to the monitor; mappings act on presses.
        if trigger.kind == .midiNote, trigger.value == 0 { return }
        ControlInbox.shared.receive(trigger, source: "MIDI " + source, handled: handled)
    }

    private func runNoteMap(_ function: MIDINoteMap.Function, number: Int) -> String {
        guard let store else { return function.title }
        let setup = store.showSetup
        let session = store.session
        func run(_ name: String, _ args: JSONRecord = [:]) {
            // Equipment runs the Mac it is connected to.
            Task { _ = try? await ThisMac.$only.withValue(true) { try await store.performAsync(name, args, source: "MIDI note map") } }
        }
        func pick<T>(_ items: [T]) -> T? { items.indices.contains(number - 1) ? items[number - 1] : nil }
        func clear(_ channel: LiveChannel) { run("clear_service_layers", ["channels": [channel.rawValue]]) }
        switch function {
        case .clearAll: run("clear_service_layers", ["channels": LiveChannel.allCases.map(\.rawValue)])
        case .clearSlide: clear(.slide)
        case .clearMedia: clear(.media)
        case .clearAnnouncements: clear(.announcement)
        case .clearOverlays: clear(.overlay)
        case .clearMessages: clear(.message)
        case .clearAudio: clear(.audio); run("stop_music")
        case .clearToLogo: run("clear_to_logo")
        case .startTimer, .stopTimer, .resetTimer:
            if let timer = pick(setup.timers) { run(function.rawValue, ["timer_id": timer.id]) }
        case .selectService:
            selected.service = number
            if let service = pick(session.scheduledServices) { run("open_library_service", ["service_id": service.id]) }
        case .selectItem:
            selected.item = number
            if let item = pick(session.service.items) { run("select_item", ["item_id": item.id]) }
        case .triggerSlide:
            let item = session.service.items.first { $0.id == session.selectedItemID }
            if let item, item.slides.indices.contains(number - 1) { run("take_service_slide", ["slide_id": item.slides[number - 1].id]) }
        case .triggerMedia:
            if let asset = pick(session.service.media) { run("play_service_media", ["media_id": asset.id]) }
        case .selectMusicPlaylist: selected.music = number
        case .triggerMusic:
            let playlist = setup.musicPlaylists.indices.contains(selected.music - 1) ? setup.musicPlaylists[selected.music - 1] : setup.musicPlaylists.first
            if let playlist, playlist.trackIDs.indices.contains(number - 1) { run("play_music_playlist", ["playlist_id": playlist.id, "track_id": playlist.trackIDs[number - 1]]) }
        case .selectOverlayGroup: selected.overlays = number
        case .toggleOverlay:
            let group = setup.overlayGroups.indices.contains(selected.overlays - 1) ? setup.overlayGroups[selected.overlays - 1].itemIDs : setup.overlays.map(\.id)
            if group.indices.contains(number - 1) { run("toggle_overlay", ["overlay_id": group[number - 1]]) }
        case .selectMacroGroup: selected.macros = number
        case .triggerMacro:
            let group = setup.macroGroups.indices.contains(selected.macros - 1) ? setup.macroGroups[selected.macros - 1].itemIDs : setup.macros.map(\.id)
            if group.indices.contains(number - 1) { run("run_macro", ["macro_id": group[number - 1]]) }
        }
        return "note map " + function.title + (function.indexed ? " \(number)" : "")
    }

    private func clockTick() {
        let now = Date()
        clockTicks.append(now)
        if clockTicks.count > 96 { clockTicks.removeFirst(clockTicks.count - 96) }
        guard clockTicks.count >= 24, let first = clockTicks.first else { return }
        // 24 ticks a beat.
        let seconds = now.timeIntervalSince(first) / Double(clockTicks.count - 1) * 24
        guard seconds > 0 else { return }
        let bpm = (60 / seconds * 10).rounded() / 10
        if tempo != bpm { tempo = bpm }
    }

    func send(kind: String, channel: Int, number: Int, value: Int, destination: String?) throws {
        guard output != 0 else { throw StudioError("MIDI is not available on this device.") }
        refresh()
        let preferred = destination ?? store?.showSetup.control.midiOutput
        guard let target = destinations.first(where: { $0.name == preferred }) ?? (destination == nil ? destinations.first : nil) else {
            throw StudioError(destinations.isEmpty ? "No MIDI destinations are connected." : "There is no MIDI destination called \(destination ?? "").")
        }
        let status: UInt32 = ["note_on": 0x90, "note_off": 0x80, "control_change": 0xB0, "program_change": 0xC0][kind] ?? 0x90
        let word: UInt32 = (0x2 << 28) | ((status | UInt32(channel - 1)) << 16) | (UInt32(number & 0x7F) << 8) | (kind == "program_change" ? 0 : UInt32(value & 0x7F))
        var list = MIDIEventList()
        var packet = MIDIEventListInit(&list, ._1_0)
        var words = [word]
        packet = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &words)
        let result = MIDISendEventList(output, target.ref, &list)
        guard result == noErr else { throw StudioError("The MIDI message could not be sent (\(result)).") }
        ShowAutomation.shared.log("MIDI", "Sent \(kind.replacingOccurrences(of: "_", with: " ")) \(number) on channel \(channel) to \(target.name)", ok: true)
    }
}
