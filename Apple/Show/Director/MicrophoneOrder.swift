import Foundation

/// What a microphone Director hears is for. Each channel followed has one, chosen beside it on Settings › Director.
enum MicrophoneRole: String, Codable, CaseIterable, Identifiable {
    case lead, background, control

    var id: String { rawValue }
    var title: String {
        switch self {
        case .lead: "Leading"
        case .background: "Background singers / Choir"
        case .control: "Control room"
        }
    }
}

/// Whose microphone Director follows, decided by Jerry (December 2026). The control room comes before everyone, from the
/// moment someone talks there until they give control back, in any words. Then the background singers, because the
/// congregation sings their part. Then the leading microphones. docs/director-how-it-works.md says why.
///
/// It goes by how loud each kind of microphone is and by the words heard on it, so it is plain code with nothing to set.
struct MicrophoneOrder {
    /// Who has control. `everyone` is the usual order.
    enum Control: String, CaseIterable {
        case everyone, lead, background, controlRoom = "control_room"

        var title: String {
            switch self {
            case .everyone: "Every microphone"
            case .lead: "Leading microphones only"
            case .background: "Background singers only"
            case .controlRoom: "Control room"
            }
        }
    }

    /// What to do with words that were heard. The first word from the control room waits for a second, so a cough that
    /// sounds like a word doesn't take over the service.
    enum Verdict { case follow, wait, ignore }

    private struct Talk {
        var floor: Float = -60, average: Float = -90
        /// Seconds of voice, which run down while it is quiet.
        var run = 0.0
        var isTalking = false
        var began = Date.distantPast, lastLoud = Date.distantPast, lastWords = Date.distantPast
        /// It was loud and no words came, so it isn't someone talking or singing words. It gets another turn after this.
        var passedOverUntil = Date.distantPast
    }

    private(set) var control = Control.everyone
    /// The kinds of microphone there are.
    var hears: Set<MicrophoneRole> = [.lead] {
        didSet { if !isHeard(control) { control = .everyone } }
    }
    private var talk: [MicrophoneRole: Talk] = [:]
    private var gaveAt = Date.distantPast
    private var wordsFromControl = 0
    private var turnOf: MicrophoneRole?
    private var turnBegan = Date.distantPast

    private func isHeard(_ control: Control) -> Bool {
        switch control {
        case .everyone: true
        case .lead: hears.contains(.lead)
        case .background: hears.contains(.background)
        case .controlRoom: hears.contains(.control) && hears.count > 1
        }
    }

    // MARK: How loud

    /// Below this nobody is talking into the microphone. The control room's is higher, because its microphone is close to
    /// whoever means to use it, and soft talk near it isn't meant for Director.
    private static func quietest(_ role: MicrophoneRole) -> Float { role == .control ? -32 : -45 }
    private static let aboveNoise: Float = 12
    /// A voice this much quieter than the leader's, in the background singers' microphones, is the leader heard across the stage.
    private static let bleed: Float = 18

    /// The peak of a moment of sound, in decibels below full scale.
    mutating func level(_ role: MicrophoneRole, _ decibels: Float, seconds: Double, at now: Date) {
        var one = talk[role] ?? Talk()
        if one.isTalking, now.timeIntervalSince(one.lastLoud) > 1.2 { one.isTalking = false; one.run = 0 }
        // The noise of the room is the quietest it gets, and creeps up slowly so a noisier room is learned.
        one.floor = decibels < one.floor ? max(-90, decibels) : min(-42, one.floor + Float(seconds))
        if decibels >= max(Self.quietest(role), one.floor + Self.aboveNoise) {
            // How loud the voice is, and not the breaths in it, or a choir taking a breath would look like the leader's bleed.
            if one.run == 0, !one.isTalking { one.average = decibels } else { one.average += (decibels - one.average) * Float(min(1, seconds / 0.5)) }
            one.run = min(1, one.run + seconds)
            one.lastLoud = now
        } else { one.run = max(0, one.run - seconds / 2) }
        // A knock is over sooner than this, and a word isn't.
        if !one.isTalking, one.run >= (role == .control ? 0.4 : 0.2) { one.isTalking = true; one.began = now }
        talk[role] = one
    }

    /// The background singers' microphones only pick up the leader.
    private var isBleed: Bool {
        guard let lead = talk[.lead], lead.isTalking, let background = talk[.background] else { return false }
        return background.average < lead.average - (turnOf == .background ? Self.bleed + 6 : Self.bleed)
    }

    // MARK: One feed

    /// Whose sound goes to an engine that is given only one microphone's worth, which is one paid for by the minute.
    mutating func turn(at now: Date) -> MicrophoneRole {
        let next = whose(at: now)
        if next != turnOf { turnOf = next; turnBegan = now }
        // Humming, a click track or a noisy talkback has no words in it, so it gives way to someone who may have some.
        if control != .controlRoom, next != .lead, hears.contains(.lead), next == .control || talk[.lead]?.isTalking == true,
           now.timeIntervalSince(max(turnBegan, talk[next]?.lastWords ?? .distantPast)) > 5 {
            talk[next, default: Talk()].passedOverUntil = now.addingTimeInterval(10)
        }
        return next
    }

    private func whose(at now: Date) -> MicrophoneRole {
        func hasTurn(_ role: MicrophoneRole) -> Bool { hears.contains(role) && talk[role].map { $0.isTalking && $0.passedOverUntil < now } ?? false }
        if control == .controlRoom || hasTurn(.control) && talk[.control]!.began > gaveAt { return .control }
        if control == .lead { return .lead }
        if control == .background { return .background }
        if hasTurn(.background), !isBleed { return .background }
        return hears.contains(.lead) ? .lead : hears.contains(.background) ? .background : .control
    }

    // MARK: Words

    /// Words were heard on a microphone of this kind.
    mutating func words(_ fresh: Int, from role: MicrophoneRole, at now: Date) -> Verdict {
        if fresh > 0 { talk[role, default: Talk()].lastWords = now }
        guard role != .control else { return fromControl(fresh, at: now) }
        switch control {
        case .controlRoom: return .ignore
        case .lead: return role == .lead ? .follow : .ignore
        case .background: return role == .background ? .follow : .ignore
        case .everyone:
            let singing = talk[.background].map { now.timeIntervalSince($0.lastWords) < 3 } ?? false
            let backgroundLeads = hears.contains(.background) && singing && !isBleed
            return !hears.contains(.lead) || (role == .background) == backgroundLeads ? .follow : .ignore
        }
    }

    private mutating func fromControl(_ fresh: Int, at now: Date) -> Verdict {
        // With no other microphones there is nobody to take over from.
        guard control != .controlRoom, hears.count > 1 else { return .follow }
        // An engine gives words up to a few seconds late. Ones said before control was given back don't take it again.
        guard let talk = talk[.control], talk.began > gaveAt, now.timeIntervalSince(talk.lastLoud) < 4 else { wordsFromControl = 0; return .ignore }
        wordsFromControl += max(0, fresh)
        guard wordsFromControl > 1 else { return .wait }
        control = .controlRoom
        return .follow
    }

    /// Gives control to someone, as the control room asked, or as a person chose on screen.
    mutating func give(to next: Control, at now: Date) {
        control = isHeard(next) ? next : .everyone
        gaveAt = now
        wordsFromControl = 0
    }

    // MARK: Giving control back

    /// Reads the plain ways of giving control back, so it works with no AI. Any other wording is for the AI.
    static func given(in words: [String]) -> Control? {
        let words = Array(words.suffix(8)), said = Set(words), text = words.joined(separator: " ")
        // "Don't release control" and "I'll release control after this" aren't giving it back now.
        guard said.isDisjoint(with: ["not", "don't", "dont", "never", "before", "until", "after", "when", "if", "later"]) else { return nil }
        if isWholeRelease(words) { return .everyone }
        let releases = ["release control", "release the control", "releasing control", "releasing the control"].contains(where: text.contains)
        let gives = !said.isDisjoint(with: ["give", "giving", "allow", "allowing", "let", "release", "releasing", "follow"]) && !said.isDisjoint(with: ["control", "mic", "mics", "mikes", "mix", "microphone", "microphones"])
        guard releases || gives else { return nil }
        let named = named(in: words)
        return releases || named != .everyone || !said.isDisjoint(with: ["other", "others", "everyone", "everybody", "all"]) ? named : nil
    }

    /// These say all there is to say. After "release control", "to the choir" may still come.
    static func isWholeRelease(_ words: [String]) -> Bool {
        let text = words.suffix(6).joined(separator: " ")
        return ["follow the service", "following the service", "resume the service", "listen to everyone", "listen to everybody", "back to normal"].contains(where: text.contains)
    }

    /// Whom they gave it to, by name.
    static func named(in words: [String]) -> Control {
        let said = Set(words)
        let lead = !said.isDisjoint(with: ["lead", "leads", "leading", "leader", "leaders", "pastor", "pastor's", "preacher"])
        // A lead singer isn't one of the background singers.
        let background = !said.isDisjoint(with: ["background", "backgrounds", "choir", "singing"]) || !lead && !said.isDisjoint(with: ["singers", "vocals"])
        return lead == background ? .everyone : lead ? .lead : .background
    }

    /// The AI only says what they are doing, which a small one gets right, and plain code reads whom they named. Asked
    /// everything at once, the computer's own AI gave control away on "go back to verse two".
    static let rule = "The director of a church service talks from the control room to software that shows the slides. The software obeys only the director until the director lets go. Decide what the director is doing. shows: they want something on the screen, such as a slide, a song, a verse, a chorus, a bridge, a passage or announcements. waits: they want it to stay, wait or hold. crew: they talk to a person about cameras, lights, sound, time or what will happen. lets go: they are finished directing, or someone else takes over now. Answer with one of: shows, waits, crew, lets go."
    static let examples: [(said: String, answer: String)] = [
        ("all right follow the service", "lets go"), ("go to the chorus", "shows"), ("okay the other mics can have it now", "lets go"), ("camera two get ready", "crew"), ("verse three", "shows"), ("let the pastor take it from here", "lets go"),
        ("don't change it yet", "waits"), ("go back to the second verse", "shows"), ("we're good you can go on without me", "lets go"), ("next slide please", "shows"), ("tell the choir to stand", "crew"), ("i'm going to hold on to this for a minute", "waits"),
        ("give it to the worship leader", "lets go"), ("skip that and go to the ending", "shows"), ("the band starts after this", "crew")
    ]

    static func given(reply: String, said: [String]) -> Control? {
        HeardWords.split(reply).prefix(2) == ["lets", "go"] ? named(in: said) : nil
    }
}
