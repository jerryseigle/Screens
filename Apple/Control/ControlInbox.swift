import Foundation

/// Where every incoming control message arrives, from MIDI, OSC, TCP, UDP, HTTP or RossTalk. It feeds the
/// monitor, answers "learn" requests, and runs the steps of every mapping the message matches.
@MainActor
final class ControlInbox: ObservableObject {
    static let shared = ControlInbox()

    struct Received: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let source: String
        let trigger: ControlTrigger
        let handled: String?
        var record: JSONRecord {
            var result: JSONRecord = ["date": ISO8601DateFormatter().string(from: date), "source": source, "trigger": trigger.record]
            result["handled"] = handled
            return result
        }
    }

    @Published private(set) var recent: [Received] = []
    private var learning: CheckedContinuation<(ControlTrigger, String)?, Never>?
    private var learningKinds: Set<ControlTrigger.Kind> = []
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        store.registerNativeAsyncTool(name: "learn_control_trigger", description: "Wait for the next MIDI message, OSC address, text line or RossTalk signal and return it as a trigger for create_control_mapping, as pressing Learn does. Press the button on the controller while this waits.",
                                      inputs: CommandField.structure([
                                        CommandField("seconds", "number", "How long to wait. Defaults to 10.", required: false, min: 1, max: 60),
                                        CommandField("kinds", "array", "Only these kinds of trigger. Omit for any.", required: false, items: ["type": "string", "enum": ControlTrigger.Kind.allCases.map(\.rawValue)])
                                      ]), outputSchema: CommandField.structure([CommandField("trigger", "object", "The message heard.", required: false),
                                                                                CommandField("source", "string", "Where it came from.", required: false)])) { [self] args in
            let seconds = (args["seconds"] as? NSNumber)?.doubleValue ?? 10
            learningKinds = Set((args["kinds"] as? [String] ?? []).compactMap(ControlTrigger.Kind.init(rawValue:)))
            let heard: (ControlTrigger, String)? = await withCheckedContinuation { continuation in
                learning?.resume(returning: nil)
                learning = continuation
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(seconds))
                    self.learning?.resume(returning: nil)
                    self.learning = nil
                }
            }
            guard let heard else { throw StudioError("Nothing arrived in \(Int(seconds)) seconds. Check that the controller is connected and its input is turned on.") }
            var trigger = heard.0
            if trigger.kind == .midiControl { trigger.value = nil }
            return ["trigger": trigger.record, "source": heard.1]
        }
        store.registerNativeTool(name: "get_control_monitor", description: "Read the last messages that arrived from MIDI and the network, newest first, and what each one did.",
                                 inputs: CommandField.structure([CommandField("limit", "integer", "How many. Defaults to 30.", required: false, min: 1, max: 200)]),
                                 outputSchema: CommandField.structure([CommandField("messages", "array", "Messages, newest first.", items: ["type": "object"])]), readOnly: true) { [self] args in
            ["messages": recent.prefix((args["limit"] as? NSNumber)?.intValue ?? 30).map(\.record)]
        }
        store.registerNativeAsyncTool(name: "run_text_command", description: "Run a text command exactly as if it arrived over TCP, UDP, OSC or HTTP, to try commands before setting up a controller. Examples: next, prev, clear, clear media, go to chorus, look Worship, macro Walk in, timer start Countdown, logo, stage Wrap up.",
                                      inputs: CommandField.structure([CommandField("text", "string", "The command.")]),
                                      outputSchema: CommandField.structure([CommandField("result", "string", "What it did.")])) { [self] args in
            ["result": try await handleText(args["text"] as? String ?? "", source: "test")]
        }
    }

    /// Hands a message to learning, the monitor and the mappings. Returns what it did, if anything.
    @discardableResult
    func receive(_ trigger: ControlTrigger, source: String, handled: String? = nil) -> String? {
        if let learning, learningKinds.isEmpty || learningKinds.contains(trigger.kind) {
            // A note off or a controller returning to zero is the end of the press, not a new message.
            let release = (trigger.kind == .midiNote && trigger.value == 0) || (trigger.kind == .midiControl && trigger.value == 0)
            if !release {
                self.learning = nil
                learning.resume(returning: (trigger, source))
                note(trigger, source: source, handled: "learned")
                return "learned"
            }
        }
        var result = handled
        if let store {
            for mapping in store.showSetup.control.mappings where mapping.enabled && mapping.trigger.matches(trigger) {
                result = (result.map { $0 + ", " } ?? "") + mapping.name
                Task { await ShowAutomation.shared.run(mapping.actions, source: source + " " + mapping.name) }
            }
        }
        note(trigger, source: source, handled: result)
        return result
    }

    private func note(_ trigger: ControlTrigger, source: String, handled: String?) {
        recent.insert(Received(date: Date(), source: source, trigger: trigger, handled: handled), at: 0)
        if recent.count > 200 { recent.removeLast() }
    }

    /// A text command from TCP, UDP, HTTP, OSC or RossTalk. Mappings on the exact text win; otherwise the words are read as a command.
    func handleText(_ raw: String, source: String) async throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let store else { return "nothing" }
        let mapped = receive(ControlTrigger(kind: .text, text: text), source: source)
        if let mapped { return "ran " + mapped }
        let call = try TextCommands.parse(text, setup: store.showSetup, session: store.session)
        _ = try await ThisMac.$only.withValue(true) { try await store.performAsync(call.name, call.args, source: source) }
        ShowAutomation.shared.log(source, text, ok: true)
        return call.name
    }
}

/// Plain words other equipment can send: "next", "go to chorus", "look Worship", "macro Walk in".
/// Anything else can be sent in full as "command name {json}".
enum TextCommands {
    static let help = "next, prev, next item, prev item, clear, clear slide|media|video|overlays|messages|announcements|audio, logo, go to <section>, slide <number>, look <name>, macro <name>, overlay <name>, message <name> Field=value, hide message, stage <text>, hide stage, timer start|stop|reset <name>, music play <playlist>|stop|fade|next, test pattern <kind>|off, or a command name followed by its JSON inputs."

    @MainActor
    static func parse(_ text: String, setup: ShowSetup, session: StudioSession) throws -> (name: String, args: JSONRecord) {
        let lower = text.lowercased()
        func rest(after prefix: String) -> String { String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        func named<T>(_ items: [T], _ name: KeyPath<T, String>, _ id: KeyPath<T, String>, _ wanted: String) -> String? {
            if let number = Int(wanted), items.indices.contains(number - 1) { return items[number - 1][keyPath: id] }
            return items.first { $0[keyPath: name].localizedCaseInsensitiveCompare(wanted) == .orderedSame }?[keyPath: id]
                ?? items.first { $0[keyPath: name].lowercased().hasPrefix(wanted.lowercased()) }?[keyPath: id]
        }
        switch lower {
        case "next", "go", "next slide": return ("step_service_playback", ["action": "next_slide"])
        case "prev", "previous", "back", "previous slide": return ("step_service_playback", ["action": "previous_slide"])
        case "next item": return ("step_service_playback", ["action": "next_item"])
        case "prev item", "previous item": return ("step_service_playback", ["action": "restart_item"])
        case "clear", "clear all": return ("clear_service_layers", ["channels": LiveChannel.allCases.map(\.rawValue)])
        case "logo", "clear to logo", "clear logo": return ("clear_to_logo", [:])
        case "hide message", "clear message", "clear messages": return ("hide_message", [:])
        // The stage message is not a layer, so these take it down rather than clearing a layer.
        case "hide stage", "hide stage message", "clear stage", "clear stage message": return ("hide_stage_message", [:])
        case "music stop", "stop music": return ("stop_music", [:])
        case "music fade", "fade music": return ("fade_out_music", [:])
        case "music next", "next track": return ("next_music_track", [:])
        case "test pattern off": return ("set_test_pattern", ["pattern": "off"])
        default: break
        }
        if lower.hasPrefix("clear ") {
            let words = rest(after: "clear ").lowercased()
            let aliases = ["slide": "slide", "slides": "slide", "media": "media", "background": "media", "video": "video", "camera": "video", "cameras": "video", "video input": "video", "overlay": "overlay", "overlays": "overlay", "props": "overlay",
                           "message": "message", "messages": "message", "announcement": "announcement", "announcements": "announcement", "audio": "audio"]
            guard let channel = aliases[words] else { throw StudioError("Clear what? Try clear slide, clear media or clear all.") }
            return ("clear_service_layers", ["channels": [channel]])
        }
        if lower.hasPrefix("go to ") {
            let target = rest(after: "go to ")
            if target.lowercased().hasPrefix("slide "), let number = Int(target.dropFirst(6).trimmingCharacters(in: .whitespaces)) { return try slide(number, session: session) }
            return ("go_to_section", ["section": target.replacingOccurrences(of: "the ", with: "", options: [.anchored, .caseInsensitive])])
        }
        if lower.hasPrefix("slide "), let number = Int(rest(after: "slide ")) { return try slide(number, session: session) }
        if lower.hasPrefix("look ") {
            guard let id = named(session.savedLooks ?? [], \.name, \.id, rest(after: "look ")) else { throw StudioError("There is no Look called \(rest(after: "look ")).") }
            return ("apply_look_preset", ["preset_id": id])
        }
        if lower.hasPrefix("macro ") {
            guard let id = named(setup.macros, \.name, \.id, rest(after: "macro ")) else { throw StudioError("There is no macro called \(rest(after: "macro ")).") }
            return ("run_macro", ["macro_id": id])
        }
        if lower.hasPrefix("overlay ") {
            guard let id = named(setup.overlays, \.name, \.id, rest(after: "overlay ")) else { throw StudioError("There is no overlay called \(rest(after: "overlay ")).") }
            return ("toggle_overlay", ["overlay_id": id])
        }
        if lower.hasPrefix("stage ") { return ("show_stage_message", ["text": rest(after: "stage ")]) }
        if lower.hasPrefix("message ") {
            var words = rest(after: "message ")
            var values: [String: String] = [:]
            while let equals = words.range(of: #"\s+(\w+)=([^=]+?)(?=\s+\w+=|$)"#, options: .regularExpression) {
                let pair = words[equals].trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { values[pair[0]] = pair[1].trimmingCharacters(in: .whitespaces) }
                words.removeSubrange(equals)
            }
            guard let id = named(setup.messages, \.name, \.id, words.trimmingCharacters(in: .whitespaces)) else { throw StudioError("There is no message called \(words).") }
            return ("show_message", ["message_id": id, "values": values])
        }
        if lower.hasPrefix("timer ") {
            let parts = rest(after: "timer ").split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, ["start", "stop", "reset", "toggle"].contains(parts[0].lowercased()),
                  let id = named(setup.timers, \.name, \.id, parts[1]) else { throw StudioError("Try timer start <name>, timer stop <name> or timer reset <name>.") }
            return (parts[0].lowercased() + "_timer", ["timer_id": id])
        }
        if lower.hasPrefix("music play ") {
            guard let id = named(setup.musicPlaylists, \.name, \.id, rest(after: "music play ")) else { throw StudioError("There is no music playlist called that.") }
            return ("play_music_playlist", ["playlist_id": id])
        }
        if lower.hasPrefix("test pattern ") { return ("set_test_pattern", ["pattern": rest(after: "test pattern ").lowercased()]) }
        // Full control: a command name, then its inputs as JSON.
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        if let name = parts.first, name.contains("_") {
            let args = parts.count > 1 ? (try JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? JSONRecord ?? [:]) : [:]
            return (name, args)
        }
        throw StudioError("Screens does not know \u{201C}\(text)\u{201D}. Try: " + help)
    }

    private static func slide(_ number: Int, session: StudioSession) throws -> (name: String, args: JSONRecord) {
        let item = session.service.items.first { $0.slides.contains { $0.id == session.currentServicePlaybackSlideID } }
            ?? session.service.items.first { $0.id == session.selectedItemID }
        guard let item, item.slides.indices.contains(number - 1) else { throw StudioError("There is no slide \(number) in the current presentation.") }
        return ("take_service_slide", ["slide_id": item.slides[number - 1].id])
    }
}
