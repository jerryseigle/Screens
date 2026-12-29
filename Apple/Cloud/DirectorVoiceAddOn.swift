import Foundation

/// ElevenLabs for Director, the premium sound engine. An organization buys it on the website, with a plan or by itself, and
/// tries it free first. Its name, price and hours come from Screens Cloud, and this computer keeps none of them.
///
/// Screens Cloud gives out passes, each good for one line to ElevenLabs and a few minutes. The sound goes straight there and
/// never through Screens Cloud. ElevenLabs hangs up when a pass is over, and with nothing left there are no more passes.
@MainActor
final class DirectorVoiceAddOn: ObservableObject {
    static let shared = DirectorVoiceAddOn()

    struct Info: Equatable {
        let name: String, available: Bool, onSale: Bool, active: Bool, isLate: Bool, hours: Int, priceText: String
        /// `left` is everything paid for, and `extraLeft` the part of it bought as extra hours, which don't end with the month.
        let left: Int, extraLeft: Int, extraText: String, renews: Date?, testLeft: Int, testLength: Int

        init?(_ record: JSONRecord) {
            func number(_ name: String) -> Int { (record[name] as? NSNumber)?.intValue ?? 0 }
            guard let name = record["name"] as? String else { return nil }
            self.name = name
            available = record["available"] as? Bool ?? false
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
        var canListen: Bool { available && (left >= 10 || !active && testLeft >= 10) }
        /// Little enough is left that adding hours is worth offering.
        var runsLow: Bool { active && onSale && left < 2 * 3600 }

        var record: JSONRecord {
            var result: JSONRecord = ["name": name, "available": available, "on_sale": onSale, "active": active, "hours": hours, "price": priceText, "seconds_left": left, "extra_seconds_left": extraLeft, "extra_hours": extraText, "test_seconds_left": testLeft]
            result["renews_at"] = renews?.formatted(.iso8601)
            return result
        }
    }

    struct Pass { let token: String; let seconds: Int }
    /// Why there is no pass, and whether it is worth asking again later.
    struct NoPass: LocalizedError { let why: String; let comesBack: Bool; var errorDescription: String? { why } }

    @Published private(set) var info: Info?
    /// Screens Cloud couldn't say, as when the internet is out.
    @Published private(set) var issue: String?

    /// Asks Screens Cloud what is left. Forgets it when signed out, because it belongs to the organization.
    func load() async {
        guard CloudAccount.shared.isSignedIn else { set(nil, nil); return }
        do {
            set((try await CloudAccount.shared.call("GET", "director-voice") as? JSONRecord).flatMap(Info.init), nil)
        } catch CloudError.refused(404, _) {
            // A Screens Cloud from before it had this.
            set(nil, "It isn't available yet.")
        } catch { set(info, error.localizedDescription) }
    }

    private func set(_ next: Info?, _ problem: String?) {
        if info != next { info = next }
        if issue != problem { issue = problem }
    }

    /// One pass, for as long as Screens Cloud allows or `seconds`, whichever is less. The time comes off what is left at once.
    func pass(seconds: Int?) async throws -> Pass {
        let answer: JSONRecord
        do { answer = try await CloudAccount.shared.call("POST", "director-voice/pass", body: seconds.map { ["seconds": $0] } ?? [:]) as? JSONRecord ?? [:] } catch CloudError.signedOut {
            throw NoPass(why: "Sign in to Screens Cloud to use ElevenLabs.", comesBack: false)
        } catch { throw NoPass(why: error.localizedDescription, comesBack: true) }
        Task { await load() }
        switch answer["state"] as? String {
        case "ready":
            guard let token = answer["token"] as? String, let length = (answer["seconds"] as? NSNumber)?.intValue else { throw NoPass(why: "ElevenLabs can't be reached.", comesBack: true) }
            return Pass(token: token, seconds: length)
        case "used_up": throw NoPass(why: "The ElevenLabs hours are used up.", comesBack: false)
        case "test_over": throw NoPass(why: "The free test of ElevenLabs is over.", comesBack: false)
        default: throw NoPass(why: "ElevenLabs isn't available yet.", comesBack: false)
        }
    }

    /// How it stands, in a sentence, for Settings › Director › Sound Engine.
    var summary: String {
        guard CloudAccount.shared.isSignedIn else { return "Sign in to Screens Cloud to try it free." }
        guard let info else { return issue ?? "Checking…" }
        guard info.available else { return "It isn't available yet." }
        if info.active {
            let until = info.renews.map { " until " + $0.formatted(.dateTime.month(.wide).day()) } ?? ""
            return info.canListen ? (info.left > info.extraLeft ? Self.length(info.left - info.extraLeft) + " left" + until + (info.extraLeft >= 60 ? ", and " + Self.length(info.extraLeft) + " of extra time" : "") : Self.length(info.extraLeft) + " of extra time left") + ", counted only while Director is listening." : "This month's hours are used up. They start again" + (info.renews.map { " on " + $0.formatted(.dateTime.month(.wide).day()) } ?? " next month") + "."
        }
        if info.left >= 10 { return Self.length(info.extraLeft) + " of extra time left, counted only while Director is listening." }
        if info.isLate { return "The last payment didn't go through. Update the card on the website to use it again." }
        return info.canListen ? "Free test: " + Self.length(info.testLeft) + " left, used only while Director is listening." : "The free test is over." + (info.onSale ? " Add it on the website to keep using it." : "")
    }

    static func length(_ seconds: Int) -> String {
        if seconds >= 3600 { return (Double(seconds) / 3600).formatted(.number.precision(.fractionLength(0...1))) + " hours" }
        let minutes = max(1, seconds / 60)
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    func register(in store: StudioStore) {
        store.registerNativeAsyncTool(name: "get_director_voice", description: "Read ElevenLabs for Director, the premium sound engine on Settings › Director › Sound Engine: how much time is left, the free test, its price, and whether this organization has it. It is bought on the website (open_cloud_website billing) and chosen with set_sound_engine. When the time runs out it stops, nothing more is charged, and Director goes on with the engine on this computer.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                        CommandField("signed_in", "boolean", "This computer is signed in to Screens Cloud, which it needs."), CommandField("summary", "string", "How it stands, as the page says it."),
                                        CommandField("add_on", "object", "Its name, price, hours a month, seconds_left, extra_seconds_left (the part bought as extra hours, which stay until they are used), extra_hours (what more hours cost, bought once on the website), test_seconds_left, when the hours start again, and whether it is available, on_sale and active.", required: false),
                                        CommandField("issue", "string", "Why Screens Cloud couldn't be asked.", required: false)
                                      ])) { [self] _ in
            await load()
            var result: JSONRecord = ["signed_in": CloudAccount.shared.isSignedIn, "summary": summary]
            result["add_on"] = info?.record
            result["issue"] = issue
            return result
        }
    }
}
