import Foundation
@testable import Screens

/// Checks who comes first among the microphones, with loudness and words given at made-up times, and through Director that a
/// control room microphone does nothing yet. No microphone is opened and no sound is played.
@main @MainActor struct MicrophoneOrderChecks {
    static var failed = 0
    static func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

    /// A room with microphones, where time passes as sound is given.
    struct Room {
        var order = MicrophoneOrder(), now = Date(timeIntervalSince1970: 1_000_000)
        init(_ roles: Set<MicrophoneRole> = [.lead, .background]) { order.hears = roles }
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
        room = Room([.background])
        check(room.turn() == .background && room.say(.background) == .follow, "with no leading microphone the choir is followed")
    }

    static func saved() {
        let old = #"{"playbackEnabled":false,"playbackPort":7730,"followTiming":true,"midiSectionsEnabled":false,"midiSectionsChannel":16,"midiSections":{},"guideEnabled":false,"guideDeviceUID":"","guideChannel":1,"vocalEnabled":true,"vocalDeviceUID":"","vocalChannel":1,"vocalChannels":[1,2],"vocalLeadWords":2,"language":"en-US"}"#
        let band = try? JSONDecoder().decode(BandSyncSetup.self, from: Data(old.utf8))
        check(band?.channels(for: .lead) == [1, 2] && band?.channels(for: .control) == [], "microphones saved by an earlier version are leading microphones")
        for name in ["assemblyai", "openai"] { check(SpeechEngineChoice(saved: name) == .recommended, "\(name), which was only tried, is now the recommended engine") }
        let tested = try! JSONDecoder().decode(DirectorSetup.self, from: Data(#"{"soundEngine":"elevenlabs","ai":"openai"}"#.utf8))
        check(tested.premium && tested.soundEngine == nil && tested.ai == "openai" && SpeechEngineChoice(saved: "elevenlabs") == .recommended, "a test version's ElevenLabs is now the Premium switch, over the recommended engine")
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
        _ = try run("set_director", ["enabled": true])
        director.apply()
        let band = store.showSetup.band
        check(band.heardChannels == [1, 2] && band.vocalChannels == [1, 2, 3], "the control room's channel keeps its name and isn't listened to")
        func heard() throws -> String { try run("get_director")["heard"] as? String ?? "" }
        _ = try run("give_director_words", ["text": "welcome everybody it is good to see you", "channel": 1])
        let before = try heard()
        _ = try run("give_director_words", ["text": "go to the next item right now", "channel": 3])
        let after = try heard()
        check(before.contains("good to see you") && after == before, "nothing said in the control room is followed (\(before), \(after))")
        _ = try run("set_band_sync", ["vocal_channels": [1, 2]])
        director.apply()
        check(((try run("get_band_sync")["band"] as? JSONRecord)?["vocal"] as? JSONRecord)?["control_channels"] as? [Int] == [], "a channel that isn't followed any more is for nothing")
    }
}
