import Foundation
@testable import Screens

/// Checks who comes first among the microphones, with loudness and words given at made-up times. Then checks the control
/// room through Director itself. No microphone is opened and no sound is played.
@main @MainActor struct MicrophoneOrderChecks {
    static var failed = 0
    static func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

    /// A room with microphones, where time passes as sound is given.
    struct Room {
        var order = MicrophoneOrder(), now = Date(timeIntervalSince1970: 1_000_000)
        init(_ roles: Set<MicrophoneRole> = [.lead, .background, .control]) { order.hears = roles }
        /// Seconds of sound, each kind of microphone at its level. A voice dips between words, and any not named is silent.
        mutating func sound(_ seconds: Double, _ levels: [MicrophoneRole: Float], words: [MicrophoneRole] = []) {
            for step in 0..<Int(seconds * 50) {
                now += 0.02
                for role in order.hears { order.level(role, (levels[role] ?? -80) - (step % 25 < 4 ? 25 : 0), seconds: 0.02, at: now) }
                _ = order.turn(at: now)
                if step % 25 == 24 { for role in words { _ = order.words(1, from: role, at: now) } }
            }
        }
        mutating func turn() -> MicrophoneRole { order.turn(at: now) }
        mutating func say(_ role: MicrophoneRole, _ count: Int = 1) -> MicrophoneOrder.Verdict { order.words(count, from: role, at: now) }
    }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script.") }
        usualOrder()
        controlRoom()
        givingBack()
        saved()
        try await throughDirector()
        exit(failed == 0 ? 0 : 1)
    }

    static func usualOrder() {
        var room = Room()
        check(room.turn() == .lead, "with nobody talking the leading microphones are listened to")
        room.sound(2, [.lead: -12], words: [.lead])
        check(room.turn() == .lead && room.say(.lead) == .follow, "the lead sings alone and is followed")
        room.sound(2, [.lead: -12, .background: -15], words: [.lead, .background])
        check(room.turn() == .background && room.say(.background) == .follow && room.say(.lead) == .ignore, "the choir comes before a lead who is singing too")
        room.sound(1, [.lead: -12], words: [.lead])
        check(room.turn() == .background, "a breath doesn't lose the choir its turn")
        room.sound(3, [.lead: -12], words: [.lead])
        check(room.turn() == .lead && room.say(.lead) == .follow, "the lead is followed again once the choir stops")
        room.sound(4, [.lead: -8, .background: -34], words: [.lead, .background])
        check(room.turn() == .lead && room.say(.lead) == .follow && room.say(.background) == .ignore, "the lead heard across the stage in the choir's microphones isn't the choir")
        room = Room()
        room.sound(8, [.lead: -12, .background: -15], words: [.lead])
        check(room.turn() == .lead, "a choir that only hums, with no words, gives way to a lead who has them")
        room = Room([.background, .control])
        check(room.turn() == .background && room.say(.background) == .follow, "with no leading microphone the choir is followed")
        room = Room([.control])
        check(room.turn() == .control && room.say(.control) == .follow && room.order.control == .everyone, "one microphone, whatever it is for, is simply followed")
    }

    static func controlRoom() {
        var room = Room()
        room.sound(2, [.lead: -12, .background: -15], words: [.lead, .background])
        room.sound(0.6, [.lead: -12, .background: -15, .control: -18])
        check(room.turn() == .control, "the control room is heard as soon as it talks")
        check(room.say(.control) == .wait && room.say(.control) == .follow && room.order.control == .controlRoom, "and takes over with its second word")
        check(room.say(.lead) == .ignore && room.say(.background) == .ignore, "nobody else is followed")
        room.sound(120, [.lead: -8, .background: -10], words: [.lead, .background])
        check(room.turn() == .control && room.order.control == .controlRoom && room.say(.lead) == .ignore, "it keeps control through two minutes of singing")
        room.order.give(to: .everyone, at: room.now)
        check(room.turn() == .background && room.say(.background) == .follow, "and then the usual order is back")

        room = Room()
        room.sound(3, [.lead: -12, .control: -40], words: [.lead])
        check(room.turn() == .lead && room.say(.control, 3) == .ignore, "soft talk in the control room isn't meant for it")
        room.sound(0.2, [.lead: -12, .control: -6])
        check(room.turn() == .lead, "a knock on its microphone doesn't take over")
        room.sound(30, [.lead: -12, .control: -26], words: [.lead])
        check(room.order.control == .everyone, "a noisy talkback with no words never takes control")

        // Words arrive late, after control was given back.
        room = Room()
        room.sound(1, [.control: -18])
        _ = room.say(.control, 2)
        room.sound(1, [.control: -18])
        room.order.give(to: .lead, at: room.now)
        room.sound(0.6, [.control: -18])
        check(room.say(.control, 2) == .ignore && room.order.control == .lead, "the end of the sentence that gave control back doesn't take it again")
        check(room.say(.lead) == .follow && room.say(.background) == .ignore && room.turn() == .lead, "only the leading microphones are followed after they are given control")
        room.sound(3, [.lead: -12, .background: -8], words: [.background])
        check(room.turn() == .lead, "however loud the choir sings")
        room.sound(0.6, [.lead: -12, .background: -8, .control: -18])
        check(room.turn() == .control && room.say(.control, 2) == .follow && room.order.control == .controlRoom, "and talking in the control room takes over again")
        room.order.give(to: .background, at: room.now)
        check(room.turn() == .background && room.say(.lead) == .ignore, "the choir can be given control by itself")
        room.order.hears = [.lead, .control]
        check(room.order.control == .everyone, "a group that isn't there any more loses it")
    }

    static func givingBack() {
        func given(_ text: String) -> MicrophoneOrder.Control? { MicrophoneOrder.given(in: HeardWords.split(text)) }
        for text in ["Release control", "I'm releasing the control", "All right, follow the service", "Allow other mics to control", "okay give everybody control"] { check(given(text) == .everyone, "“\(text)” gives control back") }
        for text in ["Give control to the leading microphones", "Allow the lead mics to control", "release control to the pastor", "follow the lead mic"] { check(given(text) == .lead, "“\(text)” gives it to the lead") }
        for text in ["Give control to the background singers", "allow the singing mics", "release control to the choir"] { check(given(text) == .background, "“\(text)” gives it to the choir") }
        for text in ["Go to the chorus", "don't release control yet", "I'll release control after this song", "give me the next slide", "let me control this one", "tell the choir to stand", "let the choir sing it"] { check(given(text) == nil, "“\(text)” doesn't give it back") }
        check(MicrophoneOrder.given(reply: "Lets go.", said: HeardWords.split("let the worship leader run it")) == .lead && MicrophoneOrder.given(reply: "lets go", said: HeardWords.split("okay the singers have it")) == .background
              && MicrophoneOrder.given(reply: "lets go", said: HeardWords.split("the lead singer has it")) == .lead && MicrophoneOrder.given(reply: "lets go", said: ["i'm", "done"]) == .everyone && MicrophoneOrder.given(reply: "shows", said: ["choir"]) == nil && MicrophoneOrder.given(reply: "", said: []) == nil, "the AI says whether, and the words say to whom")
    }

    static func saved() {
        let old = #"{"playbackEnabled":false,"playbackPort":7730,"followTiming":true,"midiSectionsEnabled":false,"midiSectionsChannel":16,"midiSections":{},"guideEnabled":false,"guideDeviceUID":"","guideChannel":1,"vocalEnabled":true,"vocalDeviceUID":"","vocalChannel":1,"vocalChannels":[1,2],"vocalLeadWords":2,"language":"en-US"}"#
        let band = try? JSONDecoder().decode(BandSyncSetup.self, from: Data(old.utf8))
        check(band?.channels(for: .lead) == [1, 2] && band?.channels(for: .control) == [], "microphones saved by an earlier version are leading microphones")
        for name in ["assemblyai", "openai"] { check(SpeechEngineChoice(saved: name) == .recommended, "\(name), which was only tried, is now the recommended engine") }
        check(SpeechEngineChoice(saved: "elevenlabs") == .elevenLabs, "ElevenLabs is still ElevenLabs")
    }

    static func throughDirector() async throws {
        let store = StudioStore(storageURL: nil), director = Director.shared
        director.register(in: store)
        func run(_ name: String, _ args: JSONRecord = [:]) throws -> JSONRecord { try store.perform(name, args) }
        func refused(_ name: String, _ args: JSONRecord) -> Bool { (try? store.perform(name, args)) == nil }
        _ = try run("set_band_sync", ["vocal_channels": [1, 2, 3], "background_channels": [2], "control_channels": [3]])
        let vocal = (try run("get_band_sync")["band"] as? JSONRecord)?["vocal"] as? JSONRecord
        check(vocal?["background_channels"] as? [Int] == [2] && vocal?["control_channels"] as? [Int] == [3], "what each channel is for is saved")
        check(refused("set_band_sync", ["control_channels": [9]]), "a channel Director doesn't hear can't be the control room's")
        check(refused("give_director_control", ["to": "lead"]), "control can't be given while Director is off")
        _ = try run("set_director", ["enabled": true])
        director.apply()
        func say(_ text: String, _ channel: Int) throws -> String { try run("give_director_words", ["text": text, "channel": channel])["control"] as? String ?? "" }
        check(try say("welcome everybody it is good to see you", 1) == "everyone", "the lead talking leaves everyone in the usual order")
        check(try say("hold on right here please", 3) == "control_room", "the control room takes over")
        check(try say("release control to the choir", 1) == "control_room", "nobody else can give its control away")
        check(try say("release control to the choir", 3) == "background", "a release is heard to its end before it is acted on")
        check(try say("wait hold on please", 3) == "background", "the same breath doesn't take control again")
        try await Task.sleep(for: .seconds(1.5))
        check(try say("stay right here", 3) == "control_room", "but talking again does")
        check(try say("release control", 3) == "control_room", "a release waits a moment for a name")
        try await Task.sleep(for: .seconds(1.2))
        check(try run("get_director")["control"] as? String == "everyone", "and with nobody named everyone is followed again")
        try await Task.sleep(for: .seconds(1.5))
        check(try say("one more thing here", 3) == "control_room", "it takes over once more")
        check(try say("okay follow the service", 3) == "everyone", "and gives control back at once")
        _ = try run("give_director_control", ["to": "background"])
        check(try run("get_director")["control"] as? String == "background", "a person can give control too")
        _ = try run("give_director_control", ["to": "everyone"])
        _ = try run("set_band_sync", ["vocal_channels": [1, 2]])
        director.apply()
        check(((try run("get_band_sync")["band"] as? JSONRecord)?["vocal"] as? JSONRecord)?["control_channels"] as? [Int] == [], "a channel that isn't followed any more is for nothing")
        check(refused("give_director_control", ["to": "control_room"]), "and there is no control room to give control to")
    }
}
