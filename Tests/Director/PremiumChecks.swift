import Foundation
@testable import Screens

/// Checks Premium for Director with a stand-in for Screens Cloud: that it needs a plan to be turned on, that nothing but a
/// person ever turns it off, what listens and answers while it can't work, that it comes back by itself, and when the
/// message shows. Nothing is sent over the internet and no sound is played or heard. Run with Scripts/check-director.sh.
@main @MainActor struct PremiumChecks {
    static var failed = 0
    static func check(_ isRight: Bool, _ what: String) { print(isRight ? "ok   " : "WRONG", what); if !isRight { failed += 1 } }

    /// Answers as Screens Cloud does.
    final class Cloud {
        var signedIn = true, isUp = true, aiIsUp = true, hasAI = true, available = true
        var active = false, status: String?, left = 0, test = 0
        var answer = "ready", asked: [(path: String, body: JSONRecord?)] = []

        func ask(_ path: String, _ body: JSONRecord?) throws -> Any {
            asked.append((path, body))
            guard isUp else { throw CloudError.unreachable }
            guard signedIn else { throw CloudError.signedOut }
            switch path {
            case "director-voice":
                var record: JSONRecord = ["name": "Premium for Director", "available": available, "ai_available": hasAI, "on_sale": true, "active": active, "hours": 15, "price": 100, "every": "month",
                                          "left_seconds": left, "extra_left_seconds": 0, "extra": ["hours": 10, "price": 100], "test_seconds": 600, "test_left_seconds": test]
                record["status"] = status
                return record
            case "director-voice/pass":
                guard left >= 10 || !active && test >= 10 else { return ["state": active ? "used_up" : "test_over"] }
                let seconds = min(300, max(left, test))
                if left > 0 { left -= seconds } else { test -= seconds }
                return ["state": "ready", "token": "one", "seconds": seconds] as JSONRecord
            case "director-voice/ask":
                guard aiIsUp else { throw CloudError.refused(502, "Premium can't be reached. Try again in a moment.") }
                return answer == "ready" ? ["state": "ready", "text": "praying stay"] : ["state": answer]
            default: throw CloudError.refused(404, "Not found.")
            }
        }
    }

    static let cloud = Cloud(), premium = DirectorPremium.shared
    static let store = ScreensSession.configured(StudioStore(storageURL: nil))
    static var on: Bool { store.showSetup.director.premium }
    static func settle() async { for _ in 0..<40 { try? await Task.sleep(for: .milliseconds(20)) } }
    static var listens: SpeechEngineKind? { SpeechEngines.shared.pick?.kind }

    /// Presses the switch, and gives back what it says when it stays as it was.
    @discardableResult static func press(_ value: Bool) async -> String? {
        do { _ = try await store.performAsync("set_director_premium", ["on": value]); return nil } catch { return error.localizedDescription }
    }

    static func main() async throws {
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script.") }
        states()
        if !store.hasCommand("get_director") { Director.shared.register(in: store) }
        if !store.hasCommand("set_director_premium") { premium.register(in: store) }
        premium.ask = { _, path, body, _ in try cloud.ask(path, body) }
        premium.isSignedIn = { cloud.signedIn }
        // The person's own choices, which have to be there again whenever Premium isn't.
        _ = try store.perform("set_director", ["enabled": true, "sound_engine": "apple", "ai": "gemini", "premium": false])
        await SpeechEngines.shared.refresh()
        try await turningOn()
        await withoutInternet()
        await theAI()
        await runningOut()
        exit(failed == 0 ? 0 : 1)
    }

    static func info(active: Bool = false, status: String? = nil, left: Int = 0, test: Int = 0, available: Bool = true) -> DirectorPremium.Info? {
        var record: JSONRecord = ["name": "Premium", "available": available, "active": active, "left_seconds": left, "test_left_seconds": test]
        record["status"] = status
        return DirectorPremium.Info(record)
    }

    static func states() {
        func state(isOn: Bool = true, online: Bool = true, signedIn: Bool = true, _ info: DirectorPremium.Info?, open: Bool = false) -> DirectorPremium.State {
            DirectorPremium.state(isOn: isOn, online: online, signedIn: signedIn, info: info, hasOpenPass: open)
        }
        check(state(info(active: true, left: 900)) == .working && state(info(left: 900)) == .working && state(info(test: 60)) == .working, "a plan, extra hours or the free test is enough")
        check(state(info(active: true)) == .usedUp && state(info(status: "past_due")) == .paymentLate && state(info()) == .needsPlan && state(nil) == .checking && state(info(available: false)) == .unavailable, "and without one it knows why not")
        check(state(info(active: true), open: true) == .working, "the last of the time is used to its end")
        let plans = [info(active: true, left: 900), info(active: true), info(status: "past_due"), info(), nil]
        check(plans.allSatisfy { state(online: false, $0) == .offline && state(online: false, signedIn: false, $0) == .offline } && !DirectorPremium.State.offline.needsSomeone, "without internet it only says it is offline, whatever it knew before")
        check(state(isOn: false, info()) == .off && !DirectorPremium.State.off.needsSomeone && !DirectorPremium.State.checking.needsSomeone, "and off is off")
    }

    static func turningOn() async throws {
        var why = await press(true)
        check(!on && why?.contains("needs a plan") == true && premium.message == nil, "with no plan it stays off and says what it needs: \(why ?? "nothing")")
        cloud.signedIn = false
        why = await press(true)
        check(!on && why?.contains("Sign in") == true, "signed out it stays off: \(why ?? "nothing")")
        cloud.signedIn = true
        premium.internet(false)
        why = await press(true)
        check(!on && why?.contains("no internet") == true, "without internet the plan can't be checked: \(why ?? "nothing")")
        premium.internet(true)
        cloud.isUp = false
        why = await press(true)
        check(!on && why?.contains("can't be reached") == true, "or when Screens Cloud is out of reach: \(why ?? "nothing")")
        cloud.isUp = true
        cloud.active = true
        cloud.status = "active"
        cloud.left = 3600
        check(SettingsPage.soundEngine.access(in: store) == .open && SettingsPage.aiEngine.access(in: store) == .open, "both engines can be chosen while it is off")
        why = await press(true)
        await settle()
        check(on && why == nil && premium.works && listens == .elevenLabs && DirectorMind.shared.service == .premium, "with a plan it turns on, and its sound and its AI are used together \(why ?? "")")
        check(SettingsPage.soundEngine.access(in: store) == .hidden && SettingsPage.aiEngine.access(in: store) == .hidden && (try? store.perform("open_settings", ["page": "ai_engine"])) == nil, "and both engines' pages are hidden")
        check(store.showSetup.director.soundEngine == "apple" && store.showSetup.director.ai == "gemini", "what was chosen there is kept")
        check(SpeechEngines.shared.pickHere?.kind != .elevenLabs, "Ask AI and the guide track are never sent to it")
    }

    static func withoutInternet() async {
        premium.internet(false)
        check(on && listens != .elevenLabs && listens != nil && DirectorMind.shared.service != .premium, "when the internet goes the engine chosen takes over at once \(listens?.rawValue ?? "none")")
        check(premium.state == .offline && premium.message == nil, "with no message")
        await settle()
        check(on && premium.message == nil, "and the switch stays on")
        premium.internet(true)
        await settle()
        check(on && listens == .elevenLabs && DirectorMind.shared.service == .premium, "when it is back Premium is used again by itself")
        // Connected to a network that has no internet.
        cloud.isUp = false
        _ = try? await premium.pass(seconds: nil)
        check(on && premium.state == .offline && premium.message == nil && listens != .elevenLabs, "a network without internet is the same")
        cloud.isUp = true
        await premium.load()
        await settle()
        check(on && premium.works && listens == .elevenLabs, "and it is back once Screens Cloud answers")
        // This network blocks the sound engine and nothing else.
        SpeechEngines.shared.stopped(.elevenLabs, "Premium's sound engine can't be reached from here.", comesBack: true)
        check(on && listens != .elevenLabs && DirectorMind.shared.service == .premium && premium.message == nil && premium.summary.contains("keeps trying"), "when only its sound is blocked its AI still answers, and Settings says so")
        premium.internet(false)
        premium.internet(true)
        await settle()
        check(listens == .elevenLabs && premium.soundTrouble == nil, "on another network the sound is tried again at once")
    }

    static func theAI() async {
        let words = String(repeating: "Let us pray. ", count: 3)
        let said = try? await DirectorMind.shared.write(words, rule: "Say what they are doing.", limit: 14, .premium)
        let sent = cloud.asked.last
        check(said == "praying stay" && sent?.path == "director-voice/ask" && sent?.body?["words"] as? String == words && (sent?.body?["instructions"] as? String)?.hasPrefix("Say what") == true && sent?.body?.count == 2, "only the words go to Screens Cloud, with no key and no choice of model")
        cloud.aiIsUp = false
        _ = try? await premium.answer(words, instructions: "")
        check(premium.answers, "one failure is only tried again")
        _ = try? await premium.answer(words, instructions: "")
        check(on && !premium.answers && premium.works && listens == .elevenLabs && DirectorMind.shared.service != .premium && premium.message == nil, "after two the AI chosen answers for a while, and Premium goes on listening")
        cloud.aiIsUp = true
        premium.internet(false)
        premium.internet(true)
        await settle()
        cloud.hasAI = false
        await premium.load()
        check(!premium.answers && premium.works, "before Screens Cloud has its AI, Premium only listens")
        cloud.hasAI = true
        await premium.load()
        check(premium.answers, "and then it answers")
    }

    static func runningOut() async {
        cloud.left = 12
        _ = try? await premium.pass(seconds: nil)
        await settle()
        check(premium.works && listens == .elevenLabs && premium.message == nil, "the last pass is used to its end")
        cloud.answer = "used_up"
        do { _ = try await premium.answer("hello", instructions: ""); check(false, "no answer without hours") } catch {}
        await settle()
        check(on && premium.state == .usedUp && listens != .elevenLabs && DirectorMind.shared.service != .premium, "when the hours are used up the engines chosen take over, and the switch stays on")
        check(premium.message?.title == "Premium is out of hours" && premium.message?.detail.contains("Settings") == true, "and the main window says so: \(premium.message?.title ?? "nothing"). \(premium.message?.detail ?? "")")
        _ = try? store.perform("set_director", ["enabled": false])
        check((premium.message == nil) == !DirectorSetup.isOnScreen, "nobody hears about it while Director is off and out of sight")
        _ = try? store.perform("set_director", ["enabled": true])
        premium.internet(false)
        check(on && premium.message == nil, "without internet the message goes away")
        premium.internet(true)
        await premium.load()
        check(premium.message != nil, "and is back with it")
        _ = try? store.perform("hide_premium_message", [:])
        await premium.load()
        check(on && premium.message == nil && premium.state == .usedUp, "it can be closed, which changes nothing else")
        cloud.answer = "ready"
        cloud.left = 3600
        await premium.load()
        await settle()
        check(on && premium.works && listens == .elevenLabs && DirectorMind.shared.service == .premium && premium.message == nil, "after hours are added Premium is used again by itself")
        cloud.active = false
        cloud.left = 0
        cloud.status = "past_due"
        await premium.load()
        // The pass that was open is over.
        cloud.answer = "test_over"
        _ = try? await premium.answer("hello", instructions: "")
        check(on && premium.message?.title == "Premium has stopped", "a late card says so: \(premium.message?.detail ?? "nothing")")
        cloud.status = nil
        await premium.load()
        check(on && premium.message?.title.contains("no plan") == true, "and so does having no plan: \(premium.message?.detail ?? "nothing")")
        cloud.signedIn = false
        await premium.load()
        check(on && premium.message?.title.contains("signed out") == true, "and being signed out: \(premium.message?.detail ?? "nothing")")
        await press(false)
        await settle()
        check(!on && premium.state == .off && premium.message == nil && SettingsPage.soundEngine.access(in: store) == .open && SpeechEngines.shared.choice == .apple && DirectorMind.shared.chosen == .gemini, "it can always be turned off, and then the person's own choices are back")
    }
}
