import Foundation

/// Something Director can do. None of these clears everything, ends a stream, deletes or changes settings. The most it
/// ever takes down is the slide that is up.
enum DirectorAction: Equatable {
    /// A slide of the presentation that is up, or of the reading on the Bible page.
    case slide(id: String, occurrence: Int, name: String)
    case nextSlide, previousSlide, undo
    case section(String)
    case passage(SpokenReference)
    /// The Bible page at a book, when only the book was named. It changes no display.
    case openBible(book: String)
    case item(id: String, title: String)
    /// An item that is under way, at the slide its words were on.
    case place(itemID: String, slideID: String, title: String)
    /// The first slide of the section that is up.
    case sectionStart
    /// A welcome that stands in for an announcement while someone prays. The service stays where it was.
    case standIn(slideID: String, title: String)
    /// Takes the slide down, and no other layer.
    case clearSlide

    var title: String {
        switch self {
        case .slide(_, _, let name): name
        case .nextSlide: "Next slide"
        case .previousSlide: "Previous slide"
        case .undo: "Go back"
        case .section(let name): name
        case .passage(let reference): reference.text
        case .item(_, let title), .place(_, _, let title): title
        case .openBible(let book): "Bible: " + book
        case .sectionStart: "Back to the start of this section"
        case .standIn(_, let title): title
        case .clearSlide: "Clear the slide"
        }
    }

    /// The same thing said twice, so it is done once.
    var key: String {
        switch self {
        case .slide(let id, let occurrence, _): "slide \(id)#\(occurrence)"
        case .passage(let reference): "passage " + reference.text
        case .item(let id, _), .place(let id, _, _): "item " + id
        case .section(let name): "section " + name.lowercased()
        default: title
        }
    }
}

/// What Director knows about the service while it listens.
struct DirectorSituation {
    enum Live { case nothing, song, reading, sermon, other }
    struct Item: Equatable { let id: String; let title: String; let kind: ItemKind }

    var live = Live.nothing
    var scope = DirectorScope.item
    var waitSeconds = 6.0
    var books: [SpokenReference.Book] = []
    /// A Bible is on this computer. Without one only verses on the service's own slides can be shown.
    var hasBible = true
    /// The passage on the Bible page: its book, chapter and the verses that are up.
    var open: (book: SpokenReference.Book, chapter: Int, verse: Int, last: Int)?
    /// Chapters already in the service or named on a slide, as "GEN 1".
    var prepared: Set<String> = []
    var items: [Item] = []
    var currentItemID: String?
    /// An announcement is up, and this is what it gives way to while someone prays and there is no prayer to go to: a
    /// welcome, or nothing. Nil when what is up may stay (Jerry, December 2026).
    var behindPrayer: DirectorAction?
    /// The section names of the song that is up.
    var sections: [String] = []

    /// Whether this takes the service to a time of prayer.
    func isGoingToPray(_ action: DirectorAction?, _ cues: ServiceCues) -> Bool {
        switch action {
        case .item(let id, _), .place(let id, _, _): cues.stops.first { $0.itemID == id }?.nature == .prayer
        case .slide(let id, _, _): cues.stops.first { $0.slideID == id }?.nature == .prayer
        default: false
        }
    }

    var nextItem: Item? {
        guard let index = items.firstIndex(where: { $0.id == currentItemID }), items.indices.contains(index + 1) else { return currentItemID == nil ? items.first : nil }
        return items[index + 1]
    }
}

/// Decides whether words are an instruction or only talk. Plain rules, run at once on the computer.
enum DirectorJudge {
    struct Verdict: Equatable {
        /// From 0, only talk, to 1, plainly asked for.
        var score: Double
        var reasons: [String] = []
        /// People were sent to it, or it is about to be read.
        var isSent = false
        var isClear: Bool { score >= 0.7 }
        var isMaybe: Bool { score >= 0.3 && !isClear }
    }

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }
    private static let asks = phrases([
        "turn with me", "turn to", "turn in", "turn your", "open your bible", "open your bibles", "open to", "go to", "go with me", "go over to", "our scripture", "our text", "our reading",
        "scripture reading", "scripture lesson", "scripture comes from", "reading comes from", "reading from", "reading is", "read from", "text is", "text comes from", "passage is", "lets read", "let us read", "read with me",
        "lets look at", "let us look at", "look with me", "look at", "lets go", "found in", "stand for the reading", "join me in", "if you have your bible", "if you have your bibles", "lets turn", "flip over to",
        "put up", "pull up", "show", "bring up", "meet me in", "read my scripture", "comes from", "tonights scripture", "todays scripture", "this mornings scripture",
        "bible says in", "word says in", "scripture says in", "bible declares in", "bible tells us in", "says in", "written in"
    ])
    private static let asksAfter = phrases(["lets read", "let us read", "and it says", "it says", "it reads", "and it reads", "the bible says", "read with me", "reads like this", "says this", "when you have it say amen", "say amen", "if you are there", "and i am reading"])
    private static let mentions = phrases([
        "reminds me of", "remind you of", "just like", "like when", "like in", "like the", "you know in", "remember when", "remember in", "remember the", "story of", "talks about", "talked about", "back in", "think about", "thinking about",
        "last week", "as it was in", "kind of like", "wrote in", "when i was reading", "i was reading", "we read", "went through", "all the way from", "from genesis to", "similar to", "compare", "reference to", "days of"
    ])

    private static func count(_ list: [[String]], in words: ArraySlice<String>) -> Int {
        let words = Array(words)
        return list.filter { phrase in words.count >= phrase.count && (0...words.count - phrase.count).contains { Array(words[$0..<$0 + phrase.count]) == phrase } }.count
    }

    /// Weighs a reference by how it was said, where the service is and what was prepared. `isTime` is while people read or
    /// preach, and `isNext` is a passage the service itself has next. Anywhere else a reference is only quoted unless
    /// someone sends people to it.
    static func weigh(_ reference: SpokenReference, in words: [String], _ situation: DirectorSituation, isTime: Bool, isNext: Bool = false) -> Verdict {
        let before = words[max(0, reference.words.lowerBound - 9)..<reference.words.lowerBound]
        let after = words[reference.words.upperBound..<min(words.count, reference.words.upperBound + 12)]
        let sent = ScriptureWatch.sends(Array(before)), isRead = ScriptureWatch.isAboutToBeRead(Array(after))
        guard isTime || isNext || sent || isRead else { return Verdict(score: 0, reasons: ["only quoted"]) }
        var verdict = Verdict(score: 0.4)
        func add(_ value: Double, _ reason: String) { verdict.score += value; verdict.reasons.append(reason) }
        let asked = sent || count(asks, in: before) > 0, followed = isRead || count(asksAfter, in: after) > 0, mentioned = count(mentions, in: before) > 0
        verdict.isSent = asked || followed
        if asked { add(0.4, "asked for") }
        if followed { add(0.35, "about to be read") }
        if mentioned { add(asked ? -0.3 : -0.4, "only mentioned") }
        if situation.prepared.contains("\(reference.book.code) \(reference.chapter)") { add(0.25, "in this service") }
        if isNext { add(0.35, "it comes next") }
        else if isTime, !mentioned { add(0.2, situation.live == .reading ? "during Scripture" : "during the sermon") }
        // The last song is often still up as the preacher begins.
        if situation.live == .song, !sent { add(-0.3, "during a song") }
        // The speaker has moved on.
        if !followed, words.count - reference.words.upperBound > 22 { add(-0.25, "the talk moved on") }
        verdict.score = min(1, max(0, verdict.score))
        return verdict
    }

    /// Whether words said between the lines of a song may call for a part of it. Praise and misheard lyrics have none of
    /// these, so the AI isn't kept busy with them.
    static func mayCall(_ said: [String], _ sections: [String]) -> Bool {
        let names = Set(sections.flatMap { HeardWords.split($0) }.filter { Int($0) == nil })
        return said.contains { names.contains($0) || ["again", "more", "back", "repeat", "top", "verse", "chorus", "bridge", "vamp", "tag", "lets", "let", "take", "go", "sing", "pray"].contains($0) }
    }

    /// "One more time" or "sing it again". The word again by itself is often a misheard lyric.
    static func asksAgain(_ said: [String]) -> Bool {
        count(phrases(["more time", "repeat", "do it again", "do that again", "sing it again", "sing that again", "say it again", "say that again", "again one", "once again", "again church", "again yall", "again everybody", "go back", "back to", "run it back", "over again"]), in: said[...]) > 0 || said == ["again"]
    }

    /// Whether talk may be taking the service somewhere: it asks for something, starts something, or has a word of a part
    /// still to come. Everything else is only talk, and reading it would keep the AI from what matters.
    static func maySteer(_ said: [String], coming: Set<String>) -> Bool {
        let words = HeardWords.normalized(said)
        return words.contains { coming.contains(HeardWords.stem($0)) } || count(steers, in: words[...]) > 0 || count(asks, in: words[...]) > 0 || count(goes, in: words[...]) > 0
    }
    private static let steers = phrases(["let us", "stand", "be seated", "turn", "welcome", "next", "ready", "slide", "screen", "verse", "chapter", "scripture", "point", "number", "pray", "prayer", "bow", "sing", "song", "offering", "preach", "sermon", "text", "theme", "subject", "begin", "start", "open", "come to the", "altar", "dismiss", "announcements", "bible"])

    // MARK: Spoken directions

    struct Heard: Equatable { let action: DirectorAction; let score: Double; let end: Int; let why: String }

    /// A direction in the last words heard: a slide, a section, a verse of the open passage, an item or a point.
    static func direction(in words: [String], _ situation: DirectorSituation) -> Heard? {
        let said = words
        func last(_ phrase: String) -> Int? {
            let phrase = phrase.split(separator: " ").map(String.init)
            guard said.count >= phrase.count else { return nil }
            return (0...said.count - phrase.count).reversed().first { Array(said[$0..<$0 + phrase.count]) == phrase }.map { $0 + phrase.count }
        }
        for phrase in ["undo that", "take that back"] { if let end = last(phrase) { return Heard(action: .undo, score: 0.8, end: end, why: "asked to undo") } }
        for phrase in ["next slide please", "next slide", "go to the next slide"] { if let end = last(phrase) { return Heard(action: .nextSlide, score: 0.85, end: end, why: "asked for the next slide") } }
        for phrase in ["previous slide", "go back a slide", "last slide please", "back one slide"] { if let end = last(phrase) { return Heard(action: .previousSlide, score: 0.85, end: end, why: "asked for the slide before") } }
        if let open = situation.open, situation.live == .reading {
            for phrase in ["the next verse says", "next verse", "the following verse"] {
                if let end = last(phrase), open.book.verses.indices.contains(open.chapter - 1), open.last < open.book.verses[open.chapter - 1] {
                    let next = SpokenReference(book: open.book, chapter: open.chapter, verse: open.last + 1, words: 0..<end)
                    return Heard(action: .passage(next), score: 0.9, end: end, why: "asked for the next verse")
                }
            }
            if let reference = SpokenReference.within(said, book: open.book, chapter: open.chapter) {
                return Heard(action: .passage(reference), score: 0.85, end: reference.words.upperBound, why: "named a verse of the open passage")
            }
        }
        if situation.live == .song, let section = section(in: said, situation.sections) { return section }
        return item(in: said, situation)
    }

    private static let counts = ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "first": "1", "second": "2", "third": "3"]

    /// The part of a song named outright, such as "verse one" for Verse 1. The longest name wins.
    static func part(namedIn said: [String], of parts: [String]) -> String? {
        let said = said.map { counts[$0] ?? $0 }
        return parts.sorted { $0.count > $1.count }.first { name in
            let wanted = HeardWords.split(name).map { counts[$0] ?? $0 }
            return !wanted.isEmpty && said.count >= wanted.count && (0...said.count - wanted.count).contains { Array(said[$0..<$0 + wanted.count]) == wanted }
        }
    }

    private static func section(in said: [String], _ sections: [String]) -> Heard? {
        let leads = [["back", "to"], ["go", "to"], ["going", "to"], ["take", "it", "to"], ["to", "the", "top", "of"], ["sing", "the"], ["sing", "that"], ["one", "more", "time"], ["lets", "sing"], ["do", "the"], ["take", "us", "to"], ["straight", "to"]]
        for name in sections.sorted(by: { $0.count > $1.count }) {
            let wanted = HeardWords.split(name).map { counts[$0] ?? $0 }
            guard !wanted.isEmpty, said.count >= wanted.count else { continue }
            for start in (0...said.count - wanted.count).reversed() where said[start..<start + wanted.count].map({ counts[$0] ?? $0 }) == wanted {
                let before = Array(said[max(0, start - 5)..<start]), after = Array(said[(start + wanted.count)...].prefix(3))
                let led = leads.contains { lead in before.count >= lead.count && (0...before.count - lead.count).contains { Array(before[$0..<$0 + lead.count]) == lead } }
                let again = after == ["one", "more", "time"] || after.first == "again"
                if led || again { return Heard(action: .section(name), score: 0.8, end: start + wanted.count + (again ? (after.first == "again" ? 1 : 3) : 0), why: "asked for this section") }
            }
        }
        return nil
    }

    private static let goes = phrases([
        "about to have", "going to have", "go to", "going to", "move to", "moving to", "move into", "time for", "ready for", "get ready for", "now for", "next is", "next up", "lets have", "let us have", "lets do", "lets sing", "let us sing",
        "going to sing", "lets go into", "prepare for", "at this time", "come for", "begin with", "start with", "on to"
    ])

    private static func item(in said: [String], _ situation: DirectorSituation) -> Heard? {
        var best: Heard?
        for item in situation.items where item.id != situation.currentItemID {
            let title = HeardWords.normalized(item.title).filter { $0 != "the" && $0 != "a" }
            let telling = title.filter { !HeardWords.common.contains($0) }
            guard !telling.isEmpty, title.count <= 8, title.joined().count >= 4, said.count >= title.count else { continue }
            for start in (0...said.count - title.count).reversed() {
                guard zip(said[start...], title).allSatisfy({ HeardWords.likeness($0, $1) >= 0.78 }) else { continue }
                let led = count(goes, in: said[max(0, start - 7)..<start]) > 0
                let isNext = situation.nextItem?.id == item.id
                guard led || (isNext && title.count >= 2) else { break }
                let score = (led ? 0.6 : 0.3) + (isNext ? 0.2 : 0) - (count(mentions, in: said[max(0, start - 7)..<start]) > 0 ? 0.4 : 0)
                if score > best?.score ?? 0 { best = Heard(action: .item(id: item.id, title: item.title), score: score, end: start + title.count, why: led ? "said to go there" : "named the next item") }
                break
            }
        }
        return best
    }

    /// "Number two", "my second point" or "point three", counting from 1.
    static func point(in said: [String]) -> (number: Int, end: Int)? {
        for index in said.indices.reversed() {
            if ["number", "point"].contains(said[index]), let (value, after) = SpokenReference.number(said, index + 1), value <= 20 { return (value, after) }
            if said.indices.contains(index + 1), said[index + 1] == "point", let value = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7][said[index]] { return (value, index + 2) }
        }
        return nil
    }
}
