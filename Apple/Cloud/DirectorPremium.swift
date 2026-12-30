import Combine
import Foundation

/// Premium for Director: the best sound engine and the best AI together, with nothing to set up. Someone who doesn't want
/// accounts and keys of their own buys it on the website, with a plan or by itself, and tries it free first. Its name,
/// price and hours come from Screens Cloud, and this computer keeps none of them.
///
/// The sound goes straight from this computer to the engine, with passes Screens Cloud gives out for a few minutes each.
/// The words go through Screens Cloud, which adds the key, because the AI has no such passes. With nothing left there are
/// no more of either.
///
/// The switch belongs to the operator (Jerry, December 2026). Screens never turns it off: not without internet, and not when
/// the hours run out. While Premium can't work, Director uses the engines chosen underneath, and Premium comes back by itself.
/// Without internet nothing is said about it. When only a person can put it right, the main window says so.
@MainActor
final class DirectorPremium: ObservableObject {
    static let shared = DirectorPremium()

    struct Info: Equatable {
        let name: String, available: Bool, hasAI: Bool, onSale: Bool, active: Bool, isLate: Bool, hours: Int, priceText: String
        /// `left` is everything paid for, and `extraLeft` the part of it bought as extra hours, which don't end with the month.
        let left: Int, extraLeft: Int, extraText: String, renews: Date?, testLeft: Int, testLength: Int

        init?(_ record: JSONRecord) {
            func number(_ name: String) -> Int { (record[name] as? NSNumber)?.intValue ?? 0 }
            guard let name = record["name"] as? String else { return nil }
            self.name = name
            available = record["available"] as? Bool ?? false
            hasAI = record["ai_available"] as? Bool ?? false
            onSale = record["on_sale"] as? Bool ?? false
            active = record["active"] as? Bool ?? false
            isLate = !active && record["status"] is String
            hours = number("hours")
            let cents = number("price")
            priceText = (Decimal(cents) / 100).formatted(.currency(code: "USD").precision(.fractionLength(cents % 100 == 0 ? 0 : 2))) + " a " + (record["every"] as? String ?? "month")
            left = number("left_seconds")
            extraLeft = number("extra_left_seconds")
            let extra = record["extra"] as? JSONRecord ?? [:], extraHours = (extra["hours"] as? NSNumber)?.intValue ?? 0, extraCents = (extra["price"] as? NSNumber)?.intValue ?? 0
            extraText = "\(extraHours) Hours for " + (Decimal(extraCents) / 100).formatted(.currency(code: "USD").precision(.fractionLength(extraCents % 100 == 0 ? 0 : 2)))
            renews = (record["renews_at"] as? String).flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
            testLeft = number("test_left_seconds")
            testLength = number("test_seconds")
        }

        /// Screens Cloud gives no pass shorter than ten seconds.
        var hasTime: Bool { available && (left >= 10 || !active && testLeft >= 10) }
        /// Little enough is left that adding hours is worth offering.
        var runsLow: Bool { active && onSale && left < 2 * 3600 }

        var record: JSONRecord {
            var result: JSONRecord = ["name": name, "available": available, "ai_available": hasAI, "on_sale": onSale, "active": active, "hours": hours, "price": priceText, "seconds_left": left, "extra_seconds_left": extraLeft, "extra_hours": extraText, "test_seconds_left": testLeft]
            result["renews_at"] = renews?.formatted(.iso8601)
            return result
        }
    }

    /// How Premium stands now.
    enum State: String, CaseIterable {
        case off, checking, working, offline, signedOut = "signed_out", needsPlan = "needs_plan", usedUp = "used_up", paymentLate = "payment_late", unavailable
        /// Only a person can put it right, so the main window says so. Being offline is never one of these.
        var needsSomeone: Bool { [.signedOut, .needsPlan, .usedUp, .paymentLate].contains(self) }
    }

    /// The operator's switch, on this computer.
    @Published private(set) var isOn = false
    @Published private(set) var state = State.off
    @Published private(set) var info: Info?
    /// Screens Cloud couldn't say how it stands.
    @Published private(set) var issue: String?
    /// Its sound engine can't be used from here, though the internet works. Another engine listens, and it is tried again.
    @Published var soundTrouble: String?
    /// Its AI couldn't answer, so the one chosen underneath does for a while.
    @Published private(set) var aiRests = false
    /// What the operator closed the message about.
    @Published private(set) var hidden: State?

    private weak var store: StudioStore?
    private var watching: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var links: Set<AnyCancellable> = []
    /// The app is running, and not a check, which must never ask anything of the internet.
    private var isRunning = false
    private var isOnline = true
    /// Screens Cloud answered the last time something needed it.
    private var isReached = true
    /// The last pass is still open until then, though there may be no more after it.
    private var openUntil = Date.distantPast
    private var failures = 0

    /// Asks Screens Cloud. Only the checks change it, to a stand-in on this computer.
    var ask: (_ method: String, _ path: String, _ body: JSONRecord?, _ timeout: TimeInterval) async throws -> Any = {
        try await CloudAccount.shared.call($0, $1, body: $2, timeout: $3)
    }
    var isSignedIn: () -> Bool = { CloudAccount.shared.isSignedIn }

    /// It can be used now, by this computer.
    var works: Bool { state == .working }
    /// Its AI answers now.
    var answers: Bool { works && info?.hasAI == true && !aiRests }

    // MARK: How it stands

    static func state(isOn: Bool, online: Bool, signedIn: Bool, info: Info?, hasOpenPass: Bool) -> State {
        guard isOn else { return .off }
        // Without internet nothing is known, so nothing is said about hours or plans.
        guard online else { return .offline }
        guard signedIn else { return .signedOut }
        guard let info else { return .checking }
        guard info.available else { return .unavailable }
        if info.hasTime || hasOpenPass { return .working }
        return info.active ? .usedUp : info.isLate ? .paymentLate : .needsPlan
    }

    private func update() {
        let next = Self.state(isOn: isOn, online: isOnline && isReached, signedIn: isSignedIn(), info: info, hasOpenPass: openUntil > Date())
        guard next != state else { return }
        state = next
        if next == .working || next == .off {
            hidden = nil
            failures = 0
            rest(nil)
        }
        watch()
    }

    /// The internet came or went.
    func internet(_ online: Bool) {
        guard online != isOnline else { return }
        isOnline = online
        // Back at once, and then it is asked how things stand.
        if online { isReached = true; soundTrouble = nil }
        update()
        if online, isRunning, isOn { Task { await load() } }
    }

    /// Something couldn't reach Screens Cloud. Until it answers again Premium counts as offline, even on a network that
    /// says it is connected.
    private func lost() {
        isReached = false
        update()
        watch()
    }

    /// Asks Screens Cloud what is left. Forgets it when signed out, because it belongs to the organization.
    func load() async {
        guard isSignedIn() else { set(nil, nil); update(); return }
        do {
            set((try await ask("GET", "director-voice", nil, 10) as? JSONRecord).flatMap(Info.init), nil)
            isReached = true
        } catch CloudError.refused(404, _) {
            // A Screens Cloud from before it had this.
            set(nil, "It isn't available yet.")
        } catch { set(info, error.localizedDescription) }
        update()
    }

    private func set(_ next: Info?, _ problem: String?) {
        if info != next { info = next }
        if issue != problem { issue = problem }
    }

    /// Keeps asking while Premium is on and can't work, so it comes back by itself: soon after a lost connection, and
    /// every minute after someone buys it in a browser, on this computer or another.
    private func watch() {
        guard isRunning, isOn, !works, watching == nil else { return }
        watching = Task { [weak self] in
            while let self, self.isOn, !self.works {
                // The computer says when its internet is back, so there is nothing to ask until then.
                if self.isOnline { await self.load() }
                if self.works { break }
                let wait = self.state == .offline || self.state == .checking ? 10.0 : self.store?.showSetup.director.enabled == true ? 60 : 300
                try? await Task.sleep(for: .seconds(wait))
            }
            self?.watching = nil
        }
    }

    /// Lets it ask Screens Cloud, once the app has opened.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        InternetConnection.shared.$isOnline.sink { [weak self] in self?.internet($0) }.store(in: &links)
        CloudAccount.shared.objectWillChange.receive(on: RunLoop.main).map { CloudAccount.shared.church }.removeDuplicates().sink { [weak self] _ in
            // Signed in, signed out or in another organization, which has hours of its own.
            guard let self, self.isOn else { return }
            Task { await self.load() }
        }.store(in: &links)
        if isOn { Task { await load(); watch() } }
    }

    // MARK: Sound

    struct Pass { let token: String; let seconds: Int }
    /// Why there is no pass, and whether it is worth asking again later.
    struct NoPass: LocalizedError { let why: String; let comesBack: Bool; var errorDescription: String? { why } }

    /// One pass, for as long as Screens Cloud allows or `seconds`, whichever is less. The time comes off what is left at once.
    func pass(seconds: Int?) async throws -> Pass {
        let answer: JSONRecord
        do { answer = try await ask("POST", "director-voice/pass", seconds.map { ["seconds": $0] } ?? [:], 8) as? JSONRecord ?? [:] } catch CloudError.signedOut {
            update()
            throw NoPass(why: "Sign in to Screens Cloud to use Premium.", comesBack: false)
        } catch {
            if error as? CloudError == .unreachable { lost() }
            throw NoPass(why: error.localizedDescription, comesBack: true)
        }
        switch answer["state"] as? String {
        case "ready":
            guard let token = answer["token"] as? String, let length = (answer["seconds"] as? NSNumber)?.intValue else { throw NoPass(why: "Premium can't be reached.", comesBack: true) }
            openUntil = max(openUntil, Date().addingTimeInterval(Double(length)))
            Task { await load() }
            return Pass(token: token, seconds: length)
        case "used_up", "test_over":
            await ended()
            throw NoPass(why: answer["state"] as? String == "used_up" ? "Premium's hours are used up." : "The free test of Premium is over.", comesBack: false)
        default: throw NoPass(why: "Premium isn't available yet.", comesBack: false)
        }
    }

    /// Screens Cloud says there is no time left.
    private func ended() async {
        openUntil = .distantPast
        await load()
    }

    // MARK: Its AI

    /// One answer for Director. After trouble the AI chosen underneath answers for a while, so the service is never kept waiting.
    func answer(_ words: String, instructions: String) async throws -> String {
        let answer: JSONRecord
        do { answer = try await ask("POST", "director-voice/ask", ["instructions": instructions, "words": words], 12) as? JSONRecord ?? [:] } catch {
            if error as? CloudError == .unreachable { lost() } else {
                failures += 1
                if failures > 1 { rest(60) }
            }
            throw error
        }
        switch answer["state"] as? String {
        case "ready":
            failures = 0
            return answer["text"] as? String ?? ""
        case "used_up", "test_over":
            await ended()
            throw StudioError("Premium's hours are used up.")
        default:
            // It asked for more than the time listened covers, or its key isn't there yet.
            rest(300)
            throw StudioError("Premium's AI isn't answering now.")
        }
    }

    private func rest(_ seconds: Double?) {
        resting?.cancel()
        resting = nil
        if aiRests != (seconds != nil) { aiRests = seconds != nil }
        guard let seconds else { return }
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.failures = 0
            self?.aiRests = false
        }
    }

    // MARK: What people read

    /// How it stands, in a sentence or two, for Settings › Director.
    var summary: String {
        if isOn, state == .offline { return "No internet. Director works without Premium until it's back." }
        guard isSignedIn() else { return isOn ? "Sign in to Screens Cloud to use it. Director works without it until then." : Self.offer + " Sign in to Screens Cloud to try it free." }
        guard let info else { return issue ?? "Checking your plan…" }
        guard info.available else { return "It isn't available yet." }
        let time = time(info)
        guard isOn else { return Self.offer + " " + time }
        guard works else { return time + (state == .usedUp ? " Director works without it until then." : " Director works without it.") }
        if let soundTrouble { return soundTrouble + " Another sound engine is listening, and Premium keeps trying." }
        if !info.hasAI { return time + " Its AI isn't available yet, so your own AI is used." }
        return aiRests ? time + " Its AI isn't answering now, so your own AI is used." : time
    }
    private static let offer = "The most accurate sound and the best AI, with nothing to set up."

    private func time(_ info: Info) -> String {
        let until = info.renews.map { " until " + $0.formatted(.dateTime.month(.wide).day()) } ?? ""
        if info.active {
            if info.left < 10 { return "This month's hours are used up. They start again" + (info.renews.map { " on " + $0.formatted(.dateTime.month(.wide).day()) } ?? " next month") + "." }
            let extra = info.extraLeft >= 60 ? Self.length(info.extraLeft) + " of extra time" : "", month = info.left - info.extraLeft
            return (month >= 60 || extra.isEmpty ? Self.length(month) + " left" + until + (extra.isEmpty ? "" : ", and " + extra) : extra + " left") + ", counted only while Director is listening."
        }
        if info.left >= 10 { return Self.length(info.extraLeft) + " of extra time left, counted only while Director is listening." }
        if info.isLate { return "The last payment didn't go through." }
        return info.hasTime ? "Free test: " + Self.length(info.testLeft) + " left, counted only while Director is listening." : "The free test is over."
    }

    static func length(_ seconds: Int) -> String {
        if seconds >= 3600 { return (Double(seconds) / 3600).formatted(.number.precision(.fractionLength(0...1))) + " hours" }
        let minutes = max(1, seconds / 60)
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// The message in the main window: Premium is on, and only a person can put it right.
    struct Message: Equatable { let title: String, detail: String }
    var message: Message? {
        // Someone without Director in sight only hears about it while it is listening.
        guard state.needsSomeone, hidden != state, DirectorSetup.isOnScreen || store?.showSetup.director.enabled == true else { return nil }
        let owner = CloudAccount.shared.isOwner
        func detail(_ what: String, _ ownerCan: String, _ othersCan: String) -> String {
            what + "Director is working without it. " + (owner ? ownerCan + " in your account, or" : othersCan + ", or") + " turn Premium off in Settings."
        }
        return switch state {
        case .signedOut: Message(title: "Premium is on, but you're signed out", detail: "Director is working without it. Sign in to Screens Cloud to use it again, or turn Premium off in Settings.")
        case .usedUp: Message(title: "Premium is out of hours", detail: detail("They start again" + (info?.renews.map { " on " + $0.formatted(.dateTime.month(.wide).day()) } ?? " next month") + ". ", "Add hours", "Ask an owner to add hours"))
        case .paymentLate: Message(title: "Premium has stopped", detail: detail("The last payment didn't go through. ", "Update the card", "Ask an owner to update the card"))
        case .needsPlan: Message(title: "Premium is on, but there's no plan for it", detail: detail("", "Add it", "Ask an owner to add it"))
        default: nil
        }
    }

    // MARK: Commands

    /// Why it can't be turned on, in words that say what to do, or nil when it can.
    private func refusal() async -> String? {
        guard isOnline else { return "There's no internet, so Screens can't check your plan. Connect, then turn on Premium." }
        guard isSignedIn() else { return "Sign in to Screens Cloud first. Premium belongs to your organization." }
        await load()
        guard issue == nil, let info else { return "Screens Cloud can't be reached, so your plan can't be checked. Try again in a moment." }
        guard info.available else { return "Premium isn't available yet." }
        guard !info.hasTime, openUntil <= Date() else { return nil }
        let who = CloudAccount.shared.isOwner ? "Add it in your account" : "Ask an owner of your organization to add it"
        if info.active { return time(info) + (info.onSale ? " " + (CloudAccount.shared.isOwner ? "Add hours in your account" : "Ask an owner of your organization to add hours") + ", then turn on Premium." : "") }
        if info.isLate { return "The last payment for Premium didn't go through. Update the card in your account, then turn it on." }
        return "Premium needs a plan. The free test is over." + (info.onSale ? " \(who), then turn it on." : "")
    }

    func register(in store: StudioStore) {
        self.store = store
        store.sessionChanges.map(\.showSetup.director.premium).removeDuplicates().sink { [weak self] on in
            guard let self, on != self.isOn else { return }
            self.isOn = on
            self.soundTrouble = nil
            self.update()
            if on, self.isRunning { Task { await self.load() } }
        }.store(in: &links)
        let result = CommandField.structure([
            CommandField("on", "boolean", "The Premium switch on this computer. Screens never changes it by itself."),
            CommandField("state", "string", "How it stands: off, checking, working, offline (it comes back by itself), signed_out, needs_plan, used_up, payment_late or unavailable. While it is on and not working, Director uses the Sound Engine and AI Engine chosen underneath.", choices: State.allCases.map(\.rawValue)),
            CommandField("ai_answers", "boolean", "Its AI is the one that answers Director now."),
            CommandField("signed_in", "boolean", "This computer is signed in to Screens Cloud, which it needs."), CommandField("summary", "string", "How it stands, as Settings › Director says it."),
            CommandField("message", "object", "The message in the main window, with its title and detail, while Premium is on and only a person can put it right.", required: false),
            CommandField("add_on", "object", "Its name, price, hours a month, seconds_left, extra_seconds_left (the part bought as extra hours, which stay until they are used), extra_hours (what more hours cost, bought once on the website), test_seconds_left, when the hours start again, and whether it is available, on_sale and active.", required: false),
            CommandField("issue", "string", "Why Screens Cloud couldn't be asked.", required: false)
        ])
        store.registerNativeAsyncTool(name: "get_director_premium", description: "Read Premium for Director, the switch on Settings › Director that uses the best sound engine and AI together with no keys to set up: whether it is on and working, how much time is left, the free test, its price, and the message the main window shows. It is bought on the website (open_cloud_website billing). When the time runs out nothing more is charged, and Director goes on with the engines chosen underneath.",
                                      inputs: CommandField.structure([]), outputSchema: result) { [self] _ in
            await load()
            return record
        }
        store.registerNativeAsyncTool(name: "set_director_premium", description: "Turn Premium for Director on or off, as its switch on Settings › Director does. Turning it on first checks that the organization has a plan, hours or a free test for it, and says what to do when it hasn't. While it is on, AI Engine and Sound Engine are hidden, and what was chosen there is kept for when it is off or can't work.",
                                      inputs: CommandField.structure([
                                        CommandField("on", "boolean", "Whether Premium is used."),
                                        CommandField("computer_id", "string", "Another computer from get_computer_setups. Without it, this one.", required: false)
                                      ]), outputSchema: result) { [self] args in
            guard let store = self.store else { return record }
            let on = args["on"] as? Bool ?? false, other = args["computer_id"] as? String
            if on, other != nil || !isOn, let refusal = await refusal() { throw StudioError(refusal) }
            if let other { try store.perform("set_up_computer", ["computer_id": other, "command": "set_director", "arguments": ["premium": on]]) } else { try store.perform("set_director", ["premium": on]) }
            return record
        }
        store.registerNativeTool(name: "hide_premium_message", description: "Close the message the main window shows when Premium is on and has no plan or no hours left, as its X does. The switch stays as it is. The message comes back if Premium stops again later, or when Screens opens.",
                                 inputs: CommandField.structure([]), outputSchema: result) { [self] _ in
            hidden = state
            return record
        }
    }

    private var record: JSONRecord {
        var result: JSONRecord = ["on": isOn, "state": state.rawValue, "ai_answers": answers, "signed_in": isSignedIn(), "summary": summary]
        result["message"] = message.map { ["title": $0.title, "detail": $0.detail] as JSONRecord }
        result["add_on"] = info?.record
        result["issue"] = issue
        return result
    }
}
