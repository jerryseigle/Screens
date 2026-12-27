import Foundation

/// A suggestion waiting for the operator, with the time Director decides it by itself.
struct DirectorCard: Equatable, Identifiable {
    let id: String
    var action: DirectorAction
    var score: Double
    var reasons: [String]
    let madeAt: Date
    var decidesAt: Date
    /// Where its words begin, counting every word heard, to weigh it again as more is said.
    var from: Int
}

/// Director without its ears and hands: words and situations go in, and things to do or offer come out. It draws
/// nothing, plays nothing and touches no equipment, so every platform and the checks run the same rules.
struct DirectorBrain {
    /// The microphone the words came from, by its input channel. Each is counted, and follows what is up, by itself.
    typealias Voice = Int
    enum Outcome: Equatable {
        case act(DirectorAction, why: String)
        /// Get a passage ready, so showing it takes no time.
        case prepare(SpokenReference)
        case offered, withdrawn
    }

    var situation = DirectorSituation()
    private(set) var card: DirectorCard?
    /// What is followed: the song, reading or sermon that is up. Its key says when to load another.
    private(set) var scriptKey: String?
    private var script: PlaceFinder?
    private var finders: [Voice: PlaceFinder] = [:]
    /// When each microphone last had words of what is up.
    private var matched: [Voice: Date] = [:]
    /// The words heard on each microphone, in all.
    private var totals: [Voice: Int] = [:]
    /// A circling hand: at the end of this section it plays again.
    private(set) var repeats = false
    /// Where the leader called for the song to go when this section ends, as the AI understood it.
    private(set) var called: Int?
    /// The slide that was up before this one, for "one more time" said just after a section ended.
    private var last: Int?
    /// With Autonomous an AI decides everything, and none of the rules about words here are used.
    var isAutonomous = false
    /// The AI heard the slide that is up being sung.
    private var isSungHere = false
    /// The first slides of the service's other items, to notice when one begins.
    private var openings: (finder: PlaceFinder, items: [DirectorSituation.Item])?
    private var done: [String: Date] = [:]
    /// Passages the operator turned down, which need to be asked for plainly from then on.
    private var refused: [String: Int] = [:]
    /// Every word before this has been dealt with.
    private var handled: [Voice: Int] = [:]
    private var voice: Voice = 1
    private var pending: (key: String, since: Date)?
    private var prepared: String?

    // MARK: What is up

    mutating func follow(_ key: String?, _ make: () -> PlaceFinder?) {
        guard key != scriptKey else { return }
        scriptKey = key
        script = key == nil ? nil : make()
        finders = [:]
        matched = [:]
        repeats = false
        called = nil
        last = nil
    }

    /// Another slide is up, whoever put it there. Every microphone carries on from it.
    mutating func moved(to slideID: String?, occurrence: Int) {
        guard let script else { return }
        let entry = script.entries.firstIndex { $0.slideID == slideID && $0.occurrence == occurrence } ?? script.entries.firstIndex { $0.slideID == slideID }
        if let entry, let old = script.current, entry != old {
            last = old
            isSungHere = false
            if script.entries[entry].section != script.entries[old].section { repeats = false; called = nil }
        }
        self.script?.moved(to: entry, heard: 0)
        for voice in finders.keys { finders[voice]?.moved(to: entry, heard: totals[voice, default: 0]) }
    }

    /// The finder of whoever is singing or reading what is up.
    var finder: PlaceFinder? { matched.max { $0.value < $1.value }.flatMap { finders[$0.key] } ?? finders[voice] ?? script }

    /// Whether this microphone has had words of what is up in the last few seconds.
    func isFollowing(_ voice: Voice, at now: Date) -> Bool { matched[voice].map { now.timeIntervalSince($0) < 6 } ?? false }
    func isFollowed(at now: Date) -> Bool { matched.keys.contains { isFollowing($0, at: now) } }

    mutating func setOpenings(_ items: [(item: DirectorSituation.Item, words: [String])]) {
        let useful = items.filter { $0.words.count >= 3 }
        guard !useful.isEmpty else { openings = nil; return }
        openings = (PlaceFinder(style: .words, entries: useful.map { .init(slideID: $0.item.id, occurrence: 1, words: Array($0.words.prefix(24))) }), useful.map(\.item))
    }

    /// Listening began or another engine took over: its words are counted from nothing.
    mutating func startedListening(_ voice: Voice) { handled[voice] = 0; totals[voice] = 0; finders[voice] = nil; matched[voice] = nil }

    /// Something said earlier shouldn't be acted on now, as after Hold.
    mutating func skip(_ voice: Voice, to total: Int) { handled[voice] = total }

    // MARK: Autonomous

    /// Counts the words heard. What they mean is the AI's to say.
    mutating func count(_ transcript: HeardTranscript, voice: Voice) {
        self.voice = voice
        totals[voice] = transcript.total
    }

    /// The AI heard this voice sing or read what is up, and may want another slide.
    mutating func placed(_ move: SongAhead.Move?, isOnSlide: Bool, voice: Voice, at now: Date) -> [Outcome] {
        self.voice = voice
        matched[voice] = now
        if isOnSlide { isSungHere = true }
        return move.map { follow(.init(entry: $0.entry, reason: $0.reason, evidence: 0), now: now) } ?? []
    }

    // MARK: Listening

    /// Takes the last words heard and says what to do about them.
    mutating func hear(_ transcript: HeardTranscript, voice: Voice = 1, at now: Date) -> [Outcome] {
        let words = transcript.last(40), total = transcript.total
        self.voice = voice
        totals[voice] = total
        if finders[voice] == nil, var fresh = script {
            // A microphone that joins in starts from the slide that is up.
            let entry = fresh.current
            fresh = PlaceFinder(style: fresh.style, entries: fresh.entries, current: entry)
            finders[voice] = fresh
        }
        let place = finders[voice]?.place
        let move = finders[voice]?.hear(transcript.last(24), total: total)
        if let next = finders[voice]?.place, next != place, next.evidence >= 1.6 { matched[voice] = now }
        let live = situation.live
        // Someone talking while another microphone sings the song isn't singing it, so what they say counts as talk.
        if live == .song, !isFollowing(voice, at: now), isFollowed(at: now) { situation.live = .other }
        defer { situation.live = live }
        // An engine that starts over counts from nothing again.
        if total < handled[voice, default: 0] { handled[voice] = max(0, total - words.count) }
        var result: [Outcome] = []
        if let card { result += reconsider(card, words: words, total: total, now: now) }

        let start = max(0, words.count - (total - handled[voice, default: 0]))
        let fresh = Array(words[start...])
        if !fresh.isEmpty, let heard = DirectorJudge.direction(in: fresh, situation) {
            result += settle(heard.action, score: heard.score, reasons: [heard.why], end: total - fresh.count + heard.end, now: now, from: total - fresh.count)
        } else if situation.live == .sermon, let point = point(in: fresh) {
            result += settle(point.action, score: 0.75, reasons: ["announced this point"], end: total - fresh.count + point.end, now: now, from: total - fresh.count)
        } else if let found = reference(words, fresh: start, total: total, now: now) {
            result += found
        }

        if let move {
            result += follow(move, now: now)
        } else if finders[voice]?.place.map({ $0.evidence < 2 }) ?? true, let begun = begun(transcript.last(14), total: total, now: now) {
            result += begun
        }
        return result
    }

    private mutating func reference(_ words: [String], fresh: Int, total: Int, now: Date) -> [Outcome]? {
        guard !situation.books.isEmpty,
              let reference = SpokenReference.all(in: words, books: situation.books).last(where: { $0.words.upperBound > fresh }) else {
            // The book alone is enough to get its first chapter out.
            return nil
        }
        var result: [Outcome] = []
        if prepared != reference.key { prepared = reference.key; result.append(.prepare(reference)) }
        // More of it may be on the way: "twenty" can become "twenty three", and a chapter usually has a verse.
        let following = words.count - reference.words.upperBound
        if pending?.key != reference.text { pending = (reference.text, now) }
        let wait = following > 1 ? 0 : reference.isOpen ? 1.5 : reference.verse == nil ? 0.9 : following == 1 ? 0 : 0.25
        guard now.timeIntervalSince(pending!.since) >= wait else { return result }
        let verdict = DirectorJudge.weigh(reference, in: words, situation)
        let score = verdict.score - Double(refused[reference.key] ?? 0) * 0.25
        if score >= 0.3 {
            result += settle(.passage(reference), score: score, reasons: verdict.reasons, end: total - following, now: now, from: max(0, total - words.count))
        }
        return result
    }

    private mutating func point(in words: [String]) -> (action: DirectorAction, end: Int)? {
        guard let finder = script, finder.style == .points, let point = DirectorJudge.point(in: words) else { return nil }
        // A point's own slide starts with its number, or is that slide after the title.
        let numbered = finder.entries.first { entry in entry.words.first.flatMap { SpokenReference.number([$0], 0)?.value } == point.number || (entry.words.first == "point" && SpokenReference.number(entry.words, 1)?.value == point.number) }
        guard let entry = numbered else { return nil }
        return (.slide(id: entry.slideID, occurrence: entry.occurrence, name: "Point \(point.number)"), point.end)
    }

    private mutating func follow(_ move: PlaceFinder.Move, now: Date) -> [Outcome] {
        guard let entry = script?.entries[move.entry] else { return [] }
        if repeats, move.reason != .jump, let current = script?.current, script?.entries[current].section != entry.section {
            repeats = false
            return [.act(.sectionStart, why: "a circling hand, at the end of the section")]
        }
        if let target = called, move.reason != .jump, let current = script?.current, script?.entries[current].section != entry.section {
            called = nil
            return go(to: target, why: "the leader called for it")
        }
        let action = DirectorAction.slide(id: entry.slideID, occurrence: entry.occurrence, name: entry.words.prefix(6).joined(separator: " "))
        return [.act(action, why: isAutonomous ? (move.reason == .jump ? "the AI heard the song go there" : "the AI saw it coming") : move.reason == .lastWord ? "the last word was heard" : move.reason == .nextWords ? "the next slide's words were heard" : "words from another place were heard")]
    }

    /// Another item of the service has started, from its first words.
    private mutating func begun(_ words: [String], total: Int, now: Date) -> [Outcome]? {
        // Going to another item is the full service's to do.
        guard situation.scope == .service, let openings else { return nil }
        var finder = openings.finder
        guard let move = finder.hear(words, total: words.count) else { return nil }
        let item = openings.items[move.entry], isNext = item.id == situation.nextItem?.id
        guard item.id != situation.currentItemID, move.evidence >= (isNext ? 3 : 4.5) else { return nil }
        return settle(.item(id: item.id, title: item.title), score: situation.live == .nothing || isNext ? 0.75 : 0.5, reasons: ["its first words were heard"], end: total, now: now, from: total)
    }

    /// Does it, offers it or lets it go, by how sure it is and how far Director may go.
    private mutating func settle(_ action: DirectorAction, score: Double, reasons: [String], end: Int, now: Date, from: Int) -> [Outcome] {
        handled[voice] = max(handled[voice, default: 0], end)
        if let time = done[action.key], now.timeIntervalSince(time) < (isPassage(action) ? 20 : 3) { return [] }
        if case .item = action, situation.scope == .item { return [] }
        if score >= 0.7 {
            done[action.key] = now
            let withdrawn: [Outcome] = card == nil ? [] : [.withdrawn]
            card = nil
            return withdrawn + [.act(action, why: reasons.joined(separator: ", "))]
        }
        return offer(action, score: score, reasons: reasons, from: from, now: now)
    }

    private func isPassage(_ action: DirectorAction) -> Bool { if case .passage = action { true } else { false } }

    // MARK: Cards

    private mutating func offer(_ action: DirectorAction, score: Double, reasons: [String], from: Int, now: Date) -> [Outcome] {
        if card?.action.key == action.key {
            let better = max(card?.score ?? 0, score)
            card?.score = better
            return []
        }
        done[action.key] = now
        card = DirectorCard(id: UUID().uuidString, action: action, score: score, reasons: reasons, madeAt: now,
                            decidesAt: now.addingTimeInterval(situation.waitSeconds), from: from)
        return [.offered]
    }

    /// More was said while a card waits: "let's read it" settles it at once.
    private mutating func reconsider(_ waiting: DirectorCard, words: [String], total: Int, now: Date) -> [Outcome] {
        guard case .passage(let wanted) = waiting.action,
              let reference = SpokenReference.all(in: words, books: situation.books).last(where: { $0.key == wanted.key || ($0.book == wanted.book && $0.chapter == wanted.chapter) }) else { return [] }
        let verdict = DirectorJudge.weigh(reference, in: words, situation)
        card?.action = .passage(reference)
        card?.score = verdict.score
        card?.reasons = verdict.reasons
        guard verdict.isClear else { return [] }
        return decide(true, why: verdict.reasons.joined(separator: ", "))
    }

    /// What the AI made of the words up to `end`. When it is sure this is done, and otherwise offered.
    mutating func understood(_ action: DirectorAction, sure: Bool, why: String, voice: Voice, end: Int, at now: Date) -> [Outcome] {
        self.voice = voice
        if let card, card.action.key == action.key { return sure ? decide(true, why: why) : [] }
        var score = sure ? 0.85 : 0.6
        if case .passage(let reference) = action { score -= Double(refused[reference.key] ?? 0) * 0.25 }
        return settle(action, score: score, reasons: [why], end: end, now: now, from: end)
    }

    /// The AI read the words behind the card and nobody asked for anything.
    mutating func leaveCard(_ id: String) -> [Outcome] { card?.id == id ? decide(false, why: "") : [] }

    /// What the AI made of a leader's words during the song: a section by name, or nil for the same one again. It waits
    /// for the section being sung to end. When that has just ended, or nobody is singing, it goes at once.
    mutating func called(_ name: String?, during asked: Int, voice: Voice, at now: Date) -> [Outcome] {
        guard let script, let current = script.current, script.entries.indices.contains(asked) else { return [] }
        let moved = script.entries[current].section != script.entries[asked].section
        // Words of this slide heard since it came up.
        let begun = isAutonomous ? isSungHere : finders.values.contains { $0.place?.entry == current && ($0.place?.word ?? 0) > 1 }
        let from = moved || (!begun && last.map { script.entries[$0].section != script.entries[current].section } ?? false) ? (moved ? asked : last!) : current
        guard let target = name.map({ script.entry(named: $0, after: from) }) ?? script.start(of: from) else { return [] }
        // The band has already gone on.
        if moved, begun { return [] }
        if isFollowed(at: now), from == current { called = target; return [] }
        return go(to: target, why: name == nil ? "the leader asked for it again" : "the leader called for it")
    }

    private func go(to target: Int, why: String) -> [Outcome] {
        guard let script, target != script.current else { return [] }
        let entry = script.entries[target]
        return [.act(.slide(id: entry.slideID, occurrence: entry.occurrence, name: entry.name.isEmpty ? entry.words.prefix(6).joined(separator: " ") : entry.name), why: why)]
    }

    /// A circling hand. While someone's words are followed the section starts over when it ends, and otherwise at once.
    mutating func repeatSection(at now: Date) -> [Outcome] {
        // A sign comes before anything heard.
        called = nil
        if isAutonomous, !isSungHere, let last, let script, let current = script.current, script.entries[last].section != script.entries[current].section {
            // The next section went up ahead of the voice.
            return go(to: script.start(of: last), why: "a circling hand")
        }
        guard isFollowed(at: now) else { return [.act(.sectionStart, why: "a circling hand")] }
        repeats = true
        return []
    }

    /// The speaker is reading the verse on the card.
    mutating func isReading(_ key: String) -> [Outcome] {
        guard let card, case .passage(let reference) = card.action, reference.key == key else { return [] }
        self.card?.score = min(1, card.score + 0.5)
        return decide(true, why: "it is being read")
    }

    /// The time is up. It takes the better of showing it and leaving the screens alone, and when they are about even it
    /// leaves them alone.
    mutating func tick(at now: Date) -> [Outcome] {
        guard let card, now >= card.decidesAt else { return [] }
        return decide(card.score >= 0.55, why: "nobody answered, " + (card.reasons.isEmpty ? "and it was likely wanted" : card.reasons.joined(separator: ", ")))
    }

    /// The operator's answer, or Director's own.
    mutating func decide(_ show: Bool, why: String, byOperator: Bool = false) -> [Outcome] {
        guard let card else { return [] }
        self.card = nil
        if byOperator, case .passage(let reference) = card.action {
            if show { refused[reference.key] = nil } else { refused[reference.key, default: 0] += 1 }
        }
        return show ? [.withdrawn, .act(card.action, why: why)] : [.withdrawn]
    }

    /// Steady words with one left to say on this slide, so the change can land on its end.
    func isOnLastWord(_ voice: Voice) -> Bool { finders[voice]?.isOnLastWord == true }
    mutating func finishByPace(_ voice: Voice, at now: Date) -> [Outcome] { finders[voice]?.finishByPace().map { follow($0, now: now) } ?? [] }
}
