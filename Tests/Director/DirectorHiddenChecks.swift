import Foundation
@testable import Screens

/// Checks that Director is off and shows nowhere while it isn't on screen, and that a chatbot can still turn it on and set
/// all of it up. No sound is played or heard. Run with Scripts/check-director.sh.
@main @MainActor struct DirectorHiddenChecks {
    static var failed = 0
    static func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

    static let store = ScreensSession.configured(StudioStore(storageURL: nil))
    static func run(_ name: String, _ args: JSONRecord = [:]) throws -> JSONRecord { try store.perform(name, args) }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script.") }
        if !store.hasCommand("get_director") { Director.shared.register(in: store) }
        if !store.hasCommand("set_director_premium") { DirectorPremium.shared.register(in: store) }
        if !store.hasCommand("set_director_ai") { DirectorMind.shared.register(in: store) }
        if !store.hasCommand("set_sound_engine") { SpeechEngines.shared.register(in: store) }
        if !store.hasCommand("open_settings") { SettingsWindowState.shared.register(in: store) }
        check(!store.showSetup.director.enabled, "Director starts off")
        try nowhere()
        try byCommand()
        saved()
        if failed > 0 { print("\(failed) failed."); exit(1) }
        print("Director is hidden and works by command.")
    }

    static func nowhere() throws {
        guard !DirectorSetup.isOnScreen else { return check(true, "Director is on screen, so there is nothing hidden to check") }
        let its: [SettingsPage] = [.sync, .soundEngine, .aiEngine, .playbackTiming]
        check(SettingsPage.allCases.filter { !$0.isListed } == SettingsPage.allCases.filter(its.contains), "only Director's pages are left out of Settings")
        for word in ["director", "voice", "playback app", "NVIDIA", ""] {
            _ = try run("set_settings_search", ["query": word])
            let found = SettingsWindowState.shared.matches(in: store)
            check(!found.contains(where: its.contains), "searching Settings for \"\(word)\" doesn't find it")
        }
        let pages = (try run("get_settings")["pages"] as? [JSONRecord] ?? []).compactMap { $0["title"] as? String }
        check(pages.contains("Displays") && !pages.contains("Director"), "and it isn't in the list of pages")
        check(!KeyMappings.shared.entries(in: store).contains { $0.title.contains("Director") }, "Key Mappings doesn't list it")
        check(!ActionCatalog.offered.contains { $0.title.contains("Director") } && ActionCatalog.offered.count == ActionCatalog.entries.count - 2, "Add action doesn't offer it")
        check(!LinkedText.allCases.contains { $0.isOffered && $0.title.contains("Director") }, "the editors don't offer its live information")
        check(!SystemPermission.allCases.contains { $0.purpose.contains("Director") }, "Permissions doesn't name it")
    }

    static func byCommand() throws {
        check(try run("open_settings", ["page": "sync"])["page"] as? String == "sync", "a chatbot can still open its page")
        _ = try run("set_band_sync", ["vocal_channels": [1, 2], "background_channels": [2]])
        _ = try run("set_director", ["enabled": true, "follows": "service", "sound_engine": "apple", "ai": "openai"])
        let set = store.showSetup.director
        check(set.enabled && set.scope == .service && set.soundEngine == "apple" && set.ai == "openai" && store.showSetup.band.followedChannels == [1, 2], "turn it on and choose its microphones, sound engine and AI")
        for name in ["get_director", "hold_director", "answer_director_card", "undo_director", "give_director_words", "try_director_words", "get_director_ai", "set_director_ai", "get_sound_engines", "set_sound_engine", "install_sound_engine", "get_director_premium", "set_director_premium"] {
            check(store.hasCommand(name), "\(name) is there")
        }
        let macro = try run("create_macro", ["name": "Follow", "actions": [["command": "set_director", "arguments": ["enabled": true]]]])["macro_id"] as? String
        check(store.showSetup.macros.contains { $0.id == macro && $0.actions.first?.command == "set_director" }, "and use it in a macro")
    }

    /// Someone who had it on in an earlier version has no switch in sight to turn it off, so it goes off once.
    static func saved() {
        func read(_ json: String) -> ShowSetup? { try? JSONDecoder().decode(ShowSetup.self, from: Data(json.utf8)) }
        let before = read(#"{"director":{"enabled":true,"scope":"service","premium":true,"soundEngine":"apple"}}"#)
        check(before?.director.enabled == false && before?.band.vocalEnabled == false, "on in an earlier version, it is off after updating")
        check(before?.director.premium == true && before?.director.scope == .service && before?.director.soundEngine == "apple", "and everything else stays as it was chosen, Premium too")
        var now = before ?? ShowSetup()
        now.director.enabled = true
        let again = (try? JSONEncoder().encode(now)).flatMap { try? JSONDecoder().decode(ShowSetup.self, from: $0) }
        check(again?.director.enabled == true && again?.band.vocalEnabled == true, "turned on now, it is still on after Screens restarts")
    }
}
