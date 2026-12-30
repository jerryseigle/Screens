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
        /// Someone said to put it on the screens after quoting a verse and not saying which. It is found from these words.
        case lookUp([String])
        /// Something may be starting. The AI is asked about it alone.
        case check(ServiceCues.Cue)
        /// Something wanted to move the service and wasn't let, with why, for the log.
        case leftAlone(DirectorAction, why: String)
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
    /// The song's beat, from when its words were sung.
    private(set) var pace = SongPace()
    /// Whether a passage that is heard is wanted or only quoted.
    private var scripture = ScriptureWatch()
    /// The passage last left alone as a quote, and where "put it on the screens" last ended.
    private var quoted: String?, toldAt: Int?
    /// The last words as they were heard, and when.
    private var recent: [String] = [], heardAt = Date.distantPast
    private var isOnTime = false
    /// How long an engine that doesn't say when words were said takes to give them.
    static let untimedLag = 0.8
    var lag = 0.0
    /// A circling hand: at the end of this section it plays again.
    private(set) var repeats = false
    /// Where the leader called for the song to go when this section ends, as the AI understood it.
    private(set) var called: Int?
    /// The slide that was up before this one, for "one more time" said just after a section ended.
    private var last: Int?
    /// An AI is ready, so whatever isn't plain is asked about rather than guessed at.
    var hasAI = false
    /// What in the service may be starting, and every slide that has been up since Director was turned on.
    var cues = ServiceCues()
    private(set) var shown: Set<String> = []
    private var checked: [String: Date] = [:]
    /// Whether someone is praying, and the slide and words it started from.
    private(set) var prayer = PrayerWatch()
    private var prayerSlide: String?
    private var prayerFrom: [Voice: Int] = [:]
    /// The next song, once some of its words were heard and the AI was asked.
    private var suspected: (item: String, total: Int, at: Date)?
    /// The voice moved on by the AI's word and not by a rule.
    private var isFromAI = false
    /// The AI heard the slide that is up being sung.
    private var isSungHere = false
    /// The words of the whole service, to notice when another song or reading is under way.
    var knowledge = ServiceKnowledge()
    private var done: [String: Date] = [:]
    private var offered: [String: Date] = [:]
    /// Passages the operator turned down, which need to be asked for plainly from then on.
    private var refused: [String: Int] = [:]
    /// Every word before this has been dealt with.
    private var handled: [Voice: Int] = [:]
    private var voice: Voice = 1
    /// The last few words heard.
    private var newest: [String] = []
    private var pending: (key: String, since: Date)?
    private var prepared: String?

    // MARK: What is up

    mutating func follow(_ key: String?, _ make: () -> PlaceFinder?) {
        guard key != scriptKey else { return }
        if situation.live == .song { scripture.movedToSong() }
        scriptKey = key
        script = key == nil ? nil : make()
        finders = [:]
        matched = [:]
        pace = SongPace(lines: script?.entries.map { $0.text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.count } ?? [])
        repeats = false
        called = nil
        last = nil
    }

    /// Another slide is up, whoever put it there. Every microphone carries on from it.
    mutating func moved(to slideID: String?, occurrence: Int, at now: Date = Date()) {
        if let slideID { shown.insert(slideID) }
        if slideID != slideUp { slideUp = slideID; cameUpAt = totals }
        if slideID != prayerSlide {
            prayerSlide = slideID
            prayerFrom = totals
            prayer.moved(toPrayer: isPrayerUp)
        }
        guard let script else { return }
        let entry = script.entries.firstIndex { $0.slideID == slideID && $0.occurrence == occurrence } ?? script.entries.firstIndex { $0.slideID == slideID }
        if let entry, let old = script.current, entry != old {
            last = old
            isSungHere = false
            if script.entries[entry].section != script.entries[old].section { repeats = false; called = nil }
        }
        pace.moved(to: entry, at: now, onTime: isOnTime)
        isOnTime = false
        self.script?.moved(to: entry, heard: 0)
        for voice in finders.keys { finders[voice]?.moved(to: entry, heard: totals[voice, default: 0]) }
    }

    /// The finder of whoever is singing or reading what is up.
    var finder: PlaceFinder? { matched.max { $0.value < $1.value }.flatMap { finders[$0.key] } ?? finders[voice] ?? script }

    /// What is up is sung or read word for word, so its words are followed closer than any AI can answer. A verse among a
    /// sermon's slides is too.
    var isWordForWord: Bool {
        situation.live == .song || situation.live == .reading || finder.flatMap { finder in finder.current.map { finder.entries[$0].isRead } } ?? false
    }

    /// Whether this microphone has had words of what is up in the last few seconds.
    func isFollowing(_ voice: Voice, at now: Date, within seconds: Double = 6) -> Bool { matched[voice].map { now.timeIntervalSince($0) < seconds } ?? false }
    func isFollowed(at now: Date) -> Bool { matched.keys.contains { isFollowing($0, at: now) } }

    /// Listening began or another engine took over: its words are counted from nothing.
    mutating func startedListening(_ voice: Voice) { handled[voice] = 0; putUpAt[voice] = 0; cameUpAt[voice] = 0; prayerFrom[voice] = 0; totals[voice] = 0; finders[voice] = nil; matched[voice] = nil }

    /// Something said earlier shouldn't be acted on now, as after Hold.
    mutating func skip(_ voice: Voice, to total: Int) { handled[voice] = total }

    /// Director was turned on, so nothing has been up yet.
    mutating func begin() { shown = []; checked = [:]; suspected = nil }

    /// The operator put a slide up. Going back starts the service again from there, so what came after it hasn't been up.
    mutating func operatorPutUp(_ slideID: String, after later: Set<String>) {
        shown.subtract(later)
        shown.insert(slideID)
        suspected = nil; checked = [:]
        // What was said or sung before that is over. It must not take the service away from where the operator put it.
        for (voice, total) in totals { handled[voice] = max(handled[voice, default: 0], total); putUpAt[voice] = total }
    }
    /// How many words each microphone had given when the slide that is up came up.
    private var cameUpAt: [Voice: Int] = [:]
    private var slideUp: String?

    /// The words heard since the slide that is up came up, whoever put it there. The words before it were for another one.
    func sinceSlide(_ transcript: HeardTranscript, _ voice: Voice, most: Int) -> [String] { transcript.last(max(0, min(most, transcript.total - cameUpAt[voice, default: 0]))) }

    /// How many words each microphone had given when the operator last put a slide up.
    private var putUpAt: [Voice: Int] = [:]

    // MARK: Following with AI

    /// The AI heard this voice sing or read what is up, and may want another slide.
    mutating func placed(_ move: SongAhead.Move?, isOnSlide: Bool, voice: Voice, at now: Date) -> [Outcome] {
        self.voice = voice
        matched[voice] = now
        if isOnSlide { isSungHere = true }
        // It guesses when the singing is hard to hear. A slide somewhere else has to have a few of the words.
        if let move, move.reason == .jump, let script, Set(script.entries[move.entry].words.map(HeardWords.stem)).intersection(newest.filter { !HeardWords.common.contains($0) }.map(HeardWords.stem)).count < 2 { return [] }
        isFromAI = true
        defer { isFromAI = false }
        return move.map { follow(.init(entry: $0.entry, reason: $0.reason, evidence: 0), now: now) } ?? []
    }

    // MARK: Listening

    /// Takes the last words heard and says what to do about them.
    mutating func hear(_ transcript: HeardTranscript, voice: Voice = 1, at now: Date) -> [Outcome] {
        let words = transcript.last(40), total = transcript.total
        self.voice = voice
        isOnTime = false
        newest = HeardWords.normalized(transcript.last(12))
        scripture.hear(Array(words.suffix(max(0, min(words.count, total - totals[voice, default: 0] + 8)))), at: now)
        recent = words
        heardAt = now
        totals[voice] = total
        if finders[voice] == nil, var fresh = script {
            // A microphone that joins in starts from the slide that is up.
            let entry = fresh.current
            fresh = PlaceFinder(style: fresh.style, entries: fresh.entries, current: entry)
            fresh.readsOn = script?.readsOn ?? true
            finders[voice] = fresh
        }
        finders[voice]?.shown = shown
        let isSung = situation.live == .song
        let place = finders[voice]?.place
        let move = finders[voice]?.hear(transcript.last(24), total: total)
        if let next = finders[voice]?.place, next != place, next.evidence >= 1.6 { matched[voice] = now }
        if isSung, let finder = finders[voice], let place = finder.place, finder.placedAt == total, place.evidence >= 0.95, finder.back < transcript.words.count, let current = finder.current {
            let sung = transcript.words[transcript.words.count - 1 - finder.back].at.addingTimeInterval(-lag), count = finder.entries[place.entry].words.count
            if place.entry == current { pace.heard(place.entry, word: place.word, of: count, at: sung) }
            // The engine is still giving the last words of the slide before.
            else if place.entry < current { pace.isBefore(place.entry, left: count - place.word, at: sung) }
        }
        let live = situation.live
        // Someone talking while another microphone sings the song isn't singing it, so what they say counts as talk.
        if live == .song, !isFollowing(voice, at: now), isFollowed(at: now) { situation.live = .other }
        defer { situation.live = live }
        // An engine that starts over counts from nothing again.
        if total < prayerFrom[voice, default: 0] { prayerFrom[voice] = 0 }
        if total < handled[voice, default: 0] { handled[voice] = max(0, total - words.count) }
        if total < putUpAt[voice, default: 0] { putUpAt[voice] = 0 }
        if total < cameUpAt[voice, default: 0] { cameUpAt[voice] = 0 }
        var result: [Outcome] = []
        if let card { result += reconsider(card, words: words, total: total, now: now) }

        // A song or a reading is full of words said to God.
        if live != .song, live != .reading { prayer.hear(HeardWords.normalized(transcript.last(max(0, min(40, total - (prayerFrom[voice] ?? 0))))), toPrayer: isPrayerUp) }
        let cue = move == nil && situation.scope == .service && !(live == .song && isFollowing(voice, at: now)) ? cues.cue(in: Array(words.suffix(max(0, min(40, total - handled[voice, default: 0])))), at: shownSlide, item: situation.currentItemID, shown: shown, hasEnded: prayer.hasEnded, instead: situation.behindPrayer) : nil
        let start = max(0, words.count - (total - handled[voice, default: 0]))
        let fresh = Array(words[start...])
        if !fresh.isEmpty, let heard = DirectorJudge.direction(in: fresh, situation), !isItem(heard.action) || cue == nil && refusal(heard.action, .named) == nil {
            result += settle(heard.action, score: heard.score, because: .named, reasons: [heard.why], end: total - fresh.count + heard.end, now: now, from: total - fresh.count)
        } else if situation.live == .sermon, let point = point(in: fresh) {
            result += settle(point.action, score: 0.75, because: .named, reasons: ["announced this point"], end: total - fresh.count + point.end, now: now, from: total - fresh.count)
        } else if let told = told(fresh, words: words, total: total, now: now) {
            result += told
        } else if let verse = verse(in: fresh, total: total) {
            result += settle(verse.action, score: 0.85, because: .named, reasons: ["named a verse of the passage"], end: total - fresh.count + verse.end, now: now, from: total - fresh.count)
        } else {
            // A reference only mentioned a moment ago doesn't hide what is starting now.
            let found = reference(words, fresh: start, total: total, now: now) ?? []
            result += found
            if let cue, !found.contains(where: { if case .prepare = $0 { false } else { true } }) { result += weigh(cue, end: total, now: now) }
        }

        if let move {
            result += follow(move, now: now)
        } else if finders[voice].map({ $0.placedAt < total - 2 || $0.place?.evidence ?? 0 < 2 }) ?? true, let begun = begun(transcript.last(min(30, total - putUpAt[voice, default: 0])), total: total, now: now) {
            result += begun
        }
        return result
    }

    /// "Verse thirteen", said alone while a slide with a verse of that chapter is up, is that verse's slide.
    private mutating func verse(in fresh: [String], total: Int) -> (action: DirectorAction, end: Int)? {
        guard situation.live != .song, situation.live != .reading, let up = cues.stops.first(where: { $0.slideID == shownSlide }), let passage = up.reference,
              let named = SpokenReference.within(fresh, book: passage.book, chapter: passage.chapter) else { return nil }
        // It is up already, and those words are dealt with.
        guard !up.holds(named) else { handled[voice] = max(handled[voice, default: 0], total - fresh.count + named.words.upperBound); return nil }
        guard let stop = cues.stops.first(where: { $0.itemID == up.itemID && $0.holds(named) }) else { return nil }
        // "Twenty" can become "twenty three".
        if named.words.upperBound == fresh.count, let verse = named.verse, verse >= 20, verse % 10 == 0 { return nil }
        return (.slide(id: stop.slideID, occurrence: 1, name: named.text), named.words.upperBound)
    }

    private mutating func reference(_ words: [String], fresh: Int, total: Int, now: Date) -> [Outcome]? {
        guard !situation.books.isEmpty,
              let reference = SpokenReference.all(in: words, books: situation.books).last(where: { $0.words.upperBound > fresh }) else {
            // The book alone is enough to get its first chapter out.
            return nil
        }
        var result: [Outcome] = []
        scripture.named(reference, at: now)
        if prepared != reference.key { prepared = reference.key; result.append(.prepare(reference)) }
        // More of it may be on the way: "twenty" can become "twenty three", and a chapter usually has a verse.
        let following = words.count - reference.words.upperBound
        if pending?.key != reference.text { pending = (reference.text, now) }
        let wait = following > 1 ? 0 : reference.isOpen ? 1.5 : reference.verse == nil ? 0.9 : following == 1 ? 0 : 0.25
        guard now.timeIntervalSince(pending!.since) >= wait else { return result }
        if isUp(reference) {
            // Those words are dealt with. Otherwise they would bring this verse back once the reader is on the next one.
            handled[voice] = max(handled[voice, default: 0], total - following)
            return result
        }
        let stop = cues.stop(for: reference, shown: shown, in: situation.currentItemID), current = situation.items.firstIndex { $0.id == situation.currentItemID } ?? -1
        let isNext = situation.scope == .service && situation.live != .song && stop.map { 1...3 ~= $0.item - current && !shown.contains($0.slideID) } ?? false
        let verdict = DirectorJudge.weigh(reference, in: words, situation, isTime: isTimeForScripture(at: now), isNext: isNext)
        if verdict.score == 0 {
            // It is looked at again as more is said: "let's read it" makes it more than a quote.
            if quoted != reference.key { quoted = reference.key; result.append(.leftAlone(.passage(reference), why: "it was only quoted")) }
            return result
        }
        var score = verdict.score - Double(refused[reference.key] ?? 0) * 0.25, action = DirectorAction.passage(reference)
        // A verse the church put on a slide is shown there, and not from the Bible page.
        if let stop, stop.itemID == situation.currentItemID || situation.scope == .service {
            action = stop.itemID == situation.currentItemID ? .slide(id: stop.slideID, occurrence: 1, name: reference.text) : .place(itemID: stop.itemID, slideID: stop.slideID, title: reference.text)
            if reference.verse != nil { score += 0.1 }
            // Named again after it was read. A preacher says "here in Luke 7" all through a sermon.
            if shown.contains(stop.slideID), !(reference.verse == nil ? verdict.isSent : verdict.isClear) { return result }
        } else if !situation.hasBible { return result }
        if score >= 0.3 {
            result += settle(action, score: score, because: verdict.isClear ? .asked : .named, reasons: verdict.reasons, end: total - following, now: now, from: max(0, total - words.count))
        }
        return result
    }

    /// "Put it on the screens for me" is a command, whatever else is happening. It means the passage named just before, or
    /// the verse that was just quoted.
    private mutating func told(_ fresh: [String], words: [String], total: Int, now: Date) -> [Outcome]? {
        guard let command = ScriptureWatch.command(in: fresh, naming: SpokenReference.all(in: fresh, books: situation.books).map(\.words)), total - fresh.count + command.upperBound != toldAt else { return nil }
        let end = total - fresh.count + command.upperBound
        toldAt = end
        guard let reference = SpokenReference.all(in: words, books: situation.books).last ?? scripture.meant(at: now) else {
            let quoted = words.dropLast(fresh.count - command.lowerBound)
            return quoted.count >= 8 ? [.lookUp(Array(quoted.suffix(30)))] : nil
        }
        return told(reference, end: end, now: now)
    }

    private mutating func told(_ reference: SpokenReference, end: Int, now: Date) -> [Outcome] {
        guard !isUp(reference), let action = place(of: reference) ?? (situation.hasBible ? .passage(reference) : nil) else { return [] }
        // An order is followed even when the same passage was up a moment ago, but not twice for being heard twice.
        if let time = done[action.key], now.timeIntervalSince(time) > 3 { done[action.key] = nil }
        return settle(action, score: 1, because: .asked, reasons: ["told to put it on the screens"], end: end, now: now, from: end)
    }

    /// The verse that was quoted before someone said to put it on the screens.
    mutating func found(_ reference: SpokenReference, voice: Voice, at now: Date) -> [Outcome] {
        self.voice = voice
        return told(reference, end: toldAt ?? totals[voice, default: 0], now: now)
    }

    /// The passage is up already, so naming it again changes nothing. A chapter is up while any verse of it is.
    func isUp(_ reference: SpokenReference) -> Bool {
        if situation.live == .reading, let open = situation.open {
            guard open.book == reference.book, open.chapter == reference.chapter else { return false }
            return reference.verse.map { $0 >= open.verse && (reference.endVerse ?? $0) <= max(open.verse, open.last) } ?? true
        }
        return cues.stops.contains { $0.slideID == shownSlide && $0.holds(reference) }
    }

    /// Whether an AI that heard a passage named has anything to show. A chapter that was read already is only shown again
    /// for someone who sends people back to it.
    func isNew(_ reference: SpokenReference, said: [String]) -> Bool {
        guard !isUp(reference) else { return false }
        guard reference.verse == nil, let stop = cues.stop(for: reference, shown: shown, in: situation.currentItemID) else { return true }
        return !shown.contains(stop.slideID) || ScriptureWatch.sends(said + recent.suffix(12))
    }

    // MARK: The gate

    /// What a wish to change the screens rests on.
    enum Grounds {
        /// A passage was announced, as in "our scripture reading comes from". Nobody says that to God.
        case asked
        /// Its title or number was said.
        case named
        /// Someone began to pray, or finished.
        case prayerBegan, prayerEnded
        /// Its own words are being sung or read. How many it takes is weighed where they are found.
        case itsWords
        /// The AI's reading of what was said, with the words. `whole` is one that has read the whole service, which may go
        /// where no word points. `isSending` is when it took the speaker to be telling people what to do.
        case understood([String]?, whole: Bool, isSending: Bool)
    }

    private func grounds(_ cue: ServiceCues.Cue) -> Grounds {
        switch cue.kind {
        case .title: .named
        case .prayer: .prayerBegan
        case .afterPrayer: .prayerEnded
        case .words: .itsWords
        }
    }

    /// Why something may not happen now, or nil when it may. Everything that was heard passes here, whoever noticed it,
    /// before it can move the service, so a rule about when Director holds still is written once.
    private func refusal(_ action: DirectorAction, _ grounds: Grounds) -> String? {
        if isItem(action), situation.scope == .item { return "only this item is followed" }
        switch grounds {
        case .named where isItem(action) && prayer.isPraying: return "someone is praying"
        // Going to the prayer that is being prayed isn't leaving it.
        case .understood where prayer.isPraying && !(isItem(action) && !isPrayerUp && isPrayer(action)): return "someone is praying"
        case .understood(let said?, _, let isSending) where !isWanted(action, after: said, isSending: isSending): return "it was only quoted"
        case .understood(let said?, _, _) where !mayRead(action, after: said): return "nobody asked for the reading"
        case .understood(let said?, let whole, _) where !(whole ? mayGo(action, after: said) : agrees(action, with: said)): return "nothing said points there"
        default: return nil
        }
    }

    private func isPrayer(_ action: DirectorAction) -> Bool {
        switch action {
        case .item(let id, _): cues.stops.first { $0.itemID == id }?.nature == .prayer
        case .place(let id, let slideID, _): (cues.stops.first { $0.slideID == slideID } ?? cues.stops.first { $0.itemID == id })?.nature == .prayer
        default: false
        }
    }

    /// "Lord, your word says in Isaiah" is said to God. A prayer's slide is often still up when the preacher begins, with no
    /// amen heard, so it is enough that nothing was said to God lately.
    private func isTimeForScripture(at now: Date) -> Bool {
        (!prayer.isPraying || PrayerWatch.isQuiet(Array(recent.suffix(24)))) && scripture.isTime(situation.live, at: now)
    }

    /// An AI knows the Bible, so it can name the passage of any verse that is quoted. It is shown only when a book was named
    /// while people read or preach, or when someone sent them to it.
    private func isWanted(_ action: DirectorAction, after said: [String], isSending: Bool) -> Bool {
        switch action {
        case .passage, .openBible: break
        default: return true
        }
        let near = said + recent, isNamed = SpokenReference.mentionsBook(near, books: situation.books)
        if situation.live == .reading, !Set(near).isDisjoint(with: ["verse", "verses", "chapter"]) { return true }
        return ScriptureWatch.sends(near) || isNamed && (isSending || isTimeForScripture(at: heardAt))
    }

    /// A Bible reading begins when somebody asks for it or its words are read. Until then "come on in" and "give him praise"
    /// are what is said while people wait for it, whatever part comes next.
    private func mayRead(_ action: DirectorAction, after said: [String]) -> Bool {
        let id: String
        switch action {
        case .item(let item, _), .place(let item, _, _): id = item
        default: return true
        }
        guard id != situation.currentItemID, let to = situation.items.firstIndex(where: { $0.id == id }),
              situation.items[to].kind == .scripture || cues.stops.first(where: { $0.itemID == id })?.nature == .reading else { return true }
        // The words the AI was given and the few just before or after them.
        let near = said + recent.suffix(12), heard = HeardWords.normalized(near), title = HeardWords.normalized(HeardWords.split(situation.items[to].title)).filter { !HeardWords.common.contains($0) }
        return ScriptureWatch.sends(near) || SpokenReference.all(in: near, books: situation.books).contains { cues.stop(for: $0, shown: shown)?.itemID == id } || !title.isEmpty && Set(title).isSubset(of: heard)
            || knowledge.places(of: heard, besides: nil).contains { $0.part == to + 1 && $0.evidence >= 1.5 }
    }

    /// An AI that has read the whole service needs no word that points there, as long as it goes on from here. Going back
    /// to a part that has been up, or far ahead, still has to have been said.
    private func mayGo(_ action: DirectorAction, after said: [String]) -> Bool {
        switch action {
        case .item(let id, _), .place(let id, _, _):
            guard let to = situation.items.firstIndex(where: { $0.id == id }) else { return true }
            if situation.items[to].kind == .song, !knowledge.isSung(to + 1, in: said) { return false }
            let ahead = to - (situation.items.firstIndex { $0.id == situation.currentItemID } ?? -1)
            return 1...4 ~= ahead || agrees(action, with: said)
        // Someone has to have asked for it.
        case .clearSlide: return !Set(HeardWords.normalized(said)).isDisjoint(with: ["screen", "screens", "slide", "clear", "blank", "down"])
        default: return true
        }
    }

    /// Whether the words have anything to do with where the AI wants to go, because a small AI sometimes names a place
    /// nothing pointed to. The part that comes next needs nothing more.
    private func agrees(_ action: DirectorAction, with said: [String]) -> Bool {
        let words = Set(HeardWords.normalized(said).filter { !HeardWords.common.contains($0) }.map(HeardWords.stem))
        switch action {
        case .slide(let id, let occurrence, _):
            guard situation.live == .sermon || situation.live == .other, let script, let index = script.entries.firstIndex(where: { $0.slideID == id && $0.occurrence == occurrence }) else { return true }
            let on = Set(script.entries[index].words.filter { !HeardWords.common.contains($0) }.map(HeardWords.stem))
            return on.isEmpty || on.intersection(words).count >= min(2, on.count) || DirectorJudge.point(in: said) != nil
        case .item(let id, _), .place(let id, _, _):
            guard let to = situation.items.firstIndex(where: { $0.id == id }) else { return true }
            let ahead = to - (situation.items.firstIndex { $0.id == situation.currentItemID } ?? -1), isPrayer = cues.stops.first { $0.itemID == id }?.nature == .prayer
            // Announcements are left up until something else starts, so the prayer may be a little further on.
            if ahead == 1 || isPrayer && situation.behindPrayer != nil && 1...3 ~= ahead {
                // A small AI hears a prayer in any mention of God, so a prayer needs a word of one.
                guard isPrayer else { return true }
                let heard = HeardWords.normalized(said)
                // In a sermon "his father" and "lord help us" are part of the story.
                return PrayerWatch.signs(in: heard) >= (situation.live == .sermon ? 2 : 1) || !["pray", "prayer", "praying"].filter(heard.contains).isEmpty
            }
            // Nothing is up yet, so any of the first few parts may be the one that has begun.
            if situation.currentItemID == nil, to < 5, cues.stops.first(where: { $0.itemID == id })?.nature == .prayer, PrayerWatch.signs(in: HeardWords.normalized(said)) > 0 { return true }
            // All of its title's own words, such as altar and call. One of them, such as prayer, is said all the time.
            if let title = cues.stops.first(where: { $0.itemID == id })?.telling, !title.isEmpty, title.isSubset(of: words) { return true }
            return knowledge.places(of: said, besides: nil).contains { $0.part == to + 1 && $0.evidence >= 4 }
        default: return true
        }
    }

    private var isPrayerUp: Bool { cues.stops.last { $0.slideID == prayerSlide }?.nature == .prayer }
    private var shownSlide: String? { script.flatMap { script in script.current.map { script.entries[$0].slideID } } }
    private func isItem(_ action: DirectorAction) -> Bool { action.key.hasPrefix("item ") }

    // MARK: What may be starting

    /// Does something plain at once and has the AI asked about the rest. With no AI, the likely ones are done and the
    /// others are offered.
    private mutating func weigh(_ cue: ServiceCues.Cue, end: Int, now: Date) -> [Outcome] {
        if cue.isPlain { return settle(action(for: cue), score: 0.9, because: grounds(cue), reasons: [cue.why], end: end, now: now, from: end) }
        if let time = checked[cue.stop.slideID], now.timeIntervalSince(time) < 2.5 { return [] }
        checked[cue.stop.slideID] = now
        if hasAI { return [.check(cue)] }
        return settle(action(for: cue), score: cue.kind == .title ? 0.6 : 0.72, because: grounds(cue), reasons: [cue.why], end: end, now: now, from: end)
    }

    /// The AI said it is starting.
    mutating func confirmed(_ cue: ServiceCues.Cue, voice: Voice, at now: Date) -> [Outcome] {
        self.voice = voice
        return settle(action(for: cue), score: 0.9, because: grounds(cue), reasons: [cue.why], end: totals[voice, default: 0], now: now, from: totals[voice, default: 0])
    }

    private func action(for cue: ServiceCues.Cue) -> DirectorAction {
        cue.instead ?? (cue.stop.itemID == situation.currentItemID ? .slide(id: cue.stop.slideID, occurrence: 1, name: cue.stop.title) : cue.action)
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
        return [.act(action, why: isFromAI ? (move.reason == .jump ? "the AI heard the song go there" : "the AI saw it coming") : move.reason == .onTime ? "its line is over" : move.reason == .lastWord ? "the last word was heard" : move.reason == .nextWords ? "the next slide's words were heard" : "words from another place were heard")]
    }

    /// Another song or reading is under way, from any of its words. The first line is often lost in the band's entrance.
    private mutating func begun(_ words: [String], total: Int, now: Date) -> [Outcome]? {
        // Going to another item is the full service's to do.
        // In a prayer only a good run of a song's own words counts. Leaders sing out of a prayer with no amen.
        let isStillPraying = prayer.isOnPrayer
        guard situation.scope == .service, let current = situation.items.firstIndex(where: { $0.id == situation.currentItemID }) ?? (situation.live == .nothing ? -1 : nil) else { return nil }
        let next = knowledge.parts.first { $0.number > current + 1 && $0.isWords }?.number
        // Titles are taken out of a longer run of words, so half of one isn't left at its start.
        let words = Array(cues.withoutShownTitles(words, shown: shown).suffix(14)), places = knowledge.places(of: words, besides: nil)
        // A line this part has too says nothing about another having begun.
        let here = places.first { $0.part == current + 1 }?.evidence ?? 0
        for place in places.filter({ $0.part != current + 1 }).prefix(4) where place.evidence > here + 0.9 {
            guard let part = knowledge.parts.first(where: { $0.number == place.part }), part.isWords, situation.items.indices.contains(part.number - 1) else { continue }
            let isNext = part.number == next && part.number - current <= 4, isHere = part.number == current + 2
            let isTaught = situation.live == .sermon, wasUp = shown.contains(place.slideID)
            // The one that comes right after needs little. Others, and a song quoted in a sermon, need a good run.
            let need = (isHere ? 1.9 : isNext ? 2.8 : 4.5) + (isTaught ? 1.2 : 0) + (wasUp ? 2 : 0) + (isStillPraying ? 2.6 : 0)
            guard place.evidence >= need else { continue }
            let item = situation.items[part.number - 1]
            let action = DirectorAction.place(itemID: item.id, slideID: place.slideID, title: item.title)
            // So is the very next song sung from its first word: five words in a row leave nothing to ask the AI about.
            let isOpening = isHere && !wasUp && !isStillPraying && knowledge.isOpening(part, in: words)
            if !isTaught, isOpening || place.evidence >= max(need, isHere ? 3.2 : isNext ? 4.2 : 6) { return settle(action, score: 0.8, because: .itsWords, reasons: ["its words were heard"], end: total, now: now, from: total) }
            if isStillPraying { continue }
            guard hasAI else { return settle(action, score: isTaught ? 0.4 : 0.6, because: .itsWords, reasons: ["some of its words were heard"], end: total, now: now, from: total) }
            if let time = checked[item.id], now.timeIntervalSince(time) < 1.5 { continue }
            checked[item.id] = now
            // A small AI doubts badly heard lyrics. The next song's words heard again, a few words later, are enough.
            if isHere, !isTaught, !wasUp {
                if let first = suspected, first.item == item.id, now.timeIntervalSince(first.at) < 25, total - first.total >= 3 {
                    suspected = nil
                    return settle(action, score: 0.75, because: .itsWords, reasons: ["its words were heard twice"], end: total, now: now, from: total)
                }
                if suspected?.item != item.id || now.timeIntervalSince(suspected!.at) >= 25 { suspected = (item.id, total, now) }
            }
            let stop = ServiceCues.Stop(item: part.number - 1, itemID: item.id, slideID: place.slideID, title: item.title, name: [], telling: [], nature: part.nature ?? .song, isFirst: false, isAnnouncement: false)
            return [.check(.init(stop: stop, kind: .words(place.line), isPlain: false, why: "its words were heard"))]
        }
        return nil
    }

    /// Does it, offers it or lets it go, by how sure it is and how far Director may go.
    private mutating func settle(_ action: DirectorAction, score: Double, because grounds: Grounds, reasons: [String], end: Int, now: Date, from: Int) -> [Outcome] {
        if let refusal = refusal(action, grounds) { return [.leftAlone(action, why: refusal)] }
        handled[voice] = max(handled[voice, default: 0], end)
        // What was only offered has become plain.
        if let card, card.action.key == action.key, score >= 0.7 {
            self.card?.action = action
            return decide(true, why: reasons.joined(separator: ", "))
        }
        if let time = done[action.key], now.timeIntervalSince(time) < (isPassage(action) ? 20 : 3) { return [] }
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
        // Another item offered and not taken isn't offered again for a while.
        if action.key.hasPrefix("item ") {
            if let time = offered[action.key], now.timeIntervalSince(time) < 60 { return [] }
            offered[action.key] = now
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
        let verdict = DirectorJudge.weigh(reference, in: words, situation, isTime: isTimeForScripture(at: now))
        guard verdict.score > 0 else { return [] }
        card?.action = .passage(reference)
        card?.score = verdict.score
        card?.reasons = verdict.reasons
        guard verdict.isClear else { return [] }
        return decide(true, why: verdict.reasons.joined(separator: ", "))
    }

    /// What the AI made of the words up to `end`. When it is sure this is done. Otherwise it is offered, and left alone
    /// when nobody answers, because a guess must never move the service.
    mutating func understood(_ action: DirectorAction, sure: Bool, why: String, said: [String]? = nil, whole: Bool = false, isSending: Bool = false, voice: Voice, end: Int, at now: Date) -> [Outcome] {
        self.voice = voice
        heardAt = now
        let grounds = Grounds.understood(said, whole: whole, isSending: isSending)
        if let refusal = refusal(action, grounds) { return [.leftAlone(action, why: refusal)] }
        if let card, card.action.key == action.key { return sure ? decide(true, why: why) : [] }
        var score = sure ? 0.85 : 0.5
        if case .passage(let reference) = action { score -= Double(refused[reference.key] ?? 0) * 0.25 }
        return settle(action, score: score, because: grounds, reasons: [why], end: end, now: now, from: end)
    }

    /// The AI read the words as prayer, or as something else.
    mutating func read(isPraying: Bool, _ said: [String], isAnnounced: Bool) { prayer.read(isPraying: isPraying, HeardWords.normalized(said), isAnnounced: isAnnounced) }

    /// The AI heard someone praying. An AI knows a prayer well and is less good at where it belongs, so that is decided
    /// here for every AI: the prayer that comes next, or else what an announcement gives way to, or else nothing changes.
    mutating func prayed(_ said: [String], voice: Voice, end: Int, at now: Date) -> [Outcome] {
        self.voice = voice
        // The leader of a song prays between its lines and sings on, and one word to God isn't a time of prayer.
        guard situation.scope == .service, situation.live != .song, situation.live != .reading, let up = shownSlide, PrayerWatch.signs(in: HeardWords.normalized(said)) >= 2 else { return [] }
        if let stop = cues.prayer(from: up, isNews: situation.behindPrayer != nil, shown: shown) {
            return settle(action(for: .init(stop: stop, kind: .prayer, isPlain: true, why: "a prayer began")), score: 0.85, because: .prayerBegan, reasons: ["a prayer began"], end: end, now: now, from: end)
        }
        guard !isPrayerUp, let action = situation.behindPrayer else { return [] }
        return settle(action, score: 0.85, because: .prayerBegan, reasons: ["a prayer began over an announcement"], end: end, now: now, from: end)
    }

    /// Every word before this has been dealt with, so it isn't read again.
    func dealtWith(_ voice: Voice) -> Int { handled[voice, default: 0] }

    /// A slide of the service that has this passage on it.
    func place(of reference: SpokenReference) -> DirectorAction? {
        guard let stop = cues.stop(for: reference, shown: shown, in: situation.currentItemID), stop.itemID == situation.currentItemID || situation.scope == .service else { return nil }
        return stop.itemID == situation.currentItemID ? .slide(id: stop.slideID, occurrence: 1, name: reference.text) : .place(itemID: stop.itemID, slideID: stop.slideID, title: reference.text)
    }

    /// The AI read the words behind the card and nobody asked for anything.
    mutating func leaveCard(_ id: String) -> [Outcome] { card?.id == id ? decide(false, why: "") : [] }

    /// What the AI made of a leader's words during the song: a section by name, or nil for the same one again. It waits
    /// for the section being sung to end. When that has just ended, or nobody is singing, it goes at once.
    mutating func called(_ name: String?, during asked: Int, voice: Voice, at now: Date) -> [Outcome] {
        guard let script, let current = script.current, script.entries.indices.contains(asked) else { return [] }
        let moved = script.entries[current].section != script.entries[asked].section
        // Words of this slide heard since it came up.
        let begun = isSungHere || finders.values.contains { $0.place?.entry == current && ($0.place?.word ?? 0) > 1 }
        let from = moved || (!begun && last.map { script.entries[$0].section != script.entries[current].section } ?? false) ? (moved ? asked : last!) : current
        guard let target = name.map({ script.entry(named: $0, after: from) }) ?? script.again(after: from) ?? script.start(of: from) else { return [] }
        // Leaders say the name of a section as it begins. It is up, so there is nothing to go to when it ends.
        if let name, from == current, script.entries[current].name.caseInsensitiveCompare(name) == .orderedSame { return [] }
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
        if !isSungHere, !finders.values.contains(where: { $0.place?.entry == script?.current }), let last, let script, let current = script.current, script.entries[last].section != script.entries[current].section {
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

    // MARK: Changing in time

    /// A change of slide that comes by itself when its time is up, unless something is heard first.
    struct Due: Equatable {
        /// The song's beat says this slide's line is over, or the pace of the last words says the last one is being sung.
        enum By { case beat, pace }
        let at: Date
        let by: By
    }

    /// The next change that time brings, from the words heard on this microphone.
    func due(_ voice: Voice, after transcript: HeardTranscript, at now: Date) -> Due? {
        if let next = nextLine(voice, at: now) { return Due(at: next.addingTimeInterval(-0.25), by: .beat) }
        guard let left = finders[voice]?.wordsLeft else { return nil }
        // Words come from the engine a few at a time, so the pace is taken over all of the last ones.
        let recent = transcript.words.suffix(9).filter { now.timeIntervalSince($0.at) < 8 }
        guard recent.count >= 4, let first = recent.first, let last = recent.last else { return nil }
        let gap = last.at.timeIntervalSince(first.at) / Double(recent.count - 1)
        guard (0.1...1.4).contains(gap) else { return nil }
        // The next slide is there as the voice comes to the last word, so it can be read before it is sung.
        return Due(at: last.at.addingTimeInterval(gap * (Double(left) - 0.5) - (lag > 0 ? lag : 0.2)), by: .pace)
    }

    /// The time is up. Changes the slide if the song is still being sung.
    mutating func change(_ due: Due, _ voice: Voice, after transcript: HeardTranscript, at now: Date) -> [Outcome] {
        switch due.by {
        case .pace: return finders[voice]?.finishByPace().map { follow($0, now: now) } ?? []
        case .beat:
            // Nobody is singing, so the band is playing or the song is over. The next words heard start it again.
            guard let last = transcript.words.last, now.timeIntervalSince(last.at) < max(3.5, (pace.length ?? 5) * 0.8), let finder = finders[voice], isSung(finder, transcript), let move = finders[voice]?.finishOnTime() else { return [] }
            isOnTime = true
            return follow(move, now: now)
        }
    }

    /// Whether this slide is being sung, as far as the words since its line began can tell: about half as many as it has,
    /// with a couple of its own among them. A band playing between two verses, or a leader talking over it, isn't.
    private func isSung(_ finder: PlaceFinder, _ transcript: HeardTranscript) -> Bool {
        guard let start = pace.start, let count = finder.wordsToEnd, let current = finder.current else { return true }
        let since = transcript.words.reversed().prefix { $0.at.addingTimeInterval(-lag) > start.addingTimeInterval(-0.5) }.map(\.text)
        guard since.count >= max(1, count / 2) else { return false }
        return since.count { word in finder.entries[current].words.contains { HeardWords.likeness(word, $0) > 0 } } >= min(2, count)
    }

    /// When the song's beat says the next slide's line begins, unless nobody has been heard for a while. Two slides at most
    /// go by without a word of the song, so a break or a prayer isn't taken for singing.
    private func nextLine(_ voice: Voice, at now: Date) -> Date? {
        guard situation.live == .song, pace.unheard < 2, isFollowing(voice, at: now, within: (pace.length ?? 6) * 2.5), let count = finders[voice]?.wordsToEnd else { return nil }
        return pace.ends(count)
    }
}
