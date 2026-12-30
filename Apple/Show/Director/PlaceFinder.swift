import Foundation

/// Finds where a voice is in a song, a reading or a sermon from the last words heard, across the whole of it and not
/// only the slide that is up. It keeps no memory of the words, so an engine can correct them as often as it likes.
struct PlaceFinder {
    enum Style {
        /// Words sung or read as written: the next slide comes after the last word.
        case words
        /// Points talked about: a slide comes when its own words are spoken, never because the last one ended.
        case points
    }

    /// One slide in the order it plays.
    struct Entry: Equatable {
        let slideID: String
        let occurrence: Int
        /// The section and which pass through it, so a jump lands on the section's start.
        var section = ""
        /// The section's name, for when a leader calls it.
        var name = ""
        var words: [String]
        /// Its words as written, line by line, for an AI to read.
        var text = ""
        /// False for a section the arrangement leaves out. It can be sung, but nothing leads into it.
        var inOrder = true
        /// A Bible verse. It is read word for word, also where a sermon's points around it are only talked about, and it
        /// stays up until the reader has finished it.
        var isRead = false
    }

    struct Place: Equatable {
        let entry: Int
        /// Words of the entry that have been heard, counting to the last one heard.
        let word: Int
        /// Matched words behind it, weighted, so a rare word counts more than "the".
        let evidence: Double
        /// The part of it from this entry's own words, and not from the ones that led there.
        var own = 0.0
    }

    struct Move: Equatable {
        enum Reason: String { case lastWord = "last_word", nextWords = "next_words", onTime = "on_time", jump }
        let entry: Int
        let reason: Reason
        let evidence: Double
    }

    let style: Style
    let entries: [Entry]
    /// Someone who asks for a chapter, or one verse, often reads only that and talks on. So the last word of a verse brings
    /// the next one only when a range was asked for, or once they have read on by themselves.
    var readsOn = true
    /// Slides that have been up. A point made once isn't gone back to because its words are said again.
    var shown: Set<String> = []
    private let script: [(word: String, entry: Int, index: Int, weight: Double)]
    /// The entry that is up.
    private(set) var current: Int?
    /// Where the voice is. That may be the slide before the one that is up, which goes up a moment ahead of the voice, so
    /// the last words of a slide are never taken for the next one's.
    private(set) var place: Place?
    /// How many words had been heard in all when the voice was last placed.
    private(set) var placedAt = 0
    /// How many words before the newest one the last of its own was, for the time it was sung.
    private(set) var back = 0
    /// The entry before it, when its last word led here, as a section sung again is usually the one just sung.
    private var before: Int?
    /// The last word's slide change is made once, then waits for the voice to move on.
    private var finished: Int?
    /// The words heard in all when they first fitted two other places and not the slide that is up.
    private var elsewhere: Int?
    /// Words heard before someone took the song somewhere else, which say nothing about where it is now.
    private var ignore = 0
    /// How many words had been heard in all when the slide that is up came up.
    private var cameUp = 0

    init(style: Style, entries: [Entry], current: Int? = nil) {
        self.style = style
        self.entries = entries
        self.current = current
        var counts: [String: Int] = [:]
        for word in entries.flatMap(\.words) { counts[word, default: 0] += 1 }
        script = entries.enumerated().flatMap { entry, value in
            value.words.enumerated().map { index, word in (word, entry, index, Self.weight(word, counts)) }
        }
        starts = entries.indices.map { entry in entries[..<entry].reduce(0) { $0 + $1.words.count } }
        self.counts = counts
    }

    /// Where each entry's words begin in the script.
    private let starts: [Int]

    private let counts: [String: Int]
    /// A word said all the time says little about where a voice is, and so does one the song has everywhere.
    private static func weight(_ word: String, _ counts: [String: Int]) -> Double { HeardWords.common.contains(word) ? 0.4 : 1 / (1 + 0.12 * log2(Double(counts[word] ?? 1))) }
    private func weight(of entry: Int) -> Double { entries[entry].words.reduce(0) { $0 + Self.weight($1, counts) } }

    /// The operator, or anything else, put another slide up. When it is where the voice is or was going, the words so far
    /// still say where the voice is. Anywhere else, following starts again from there.
    mutating func moved(to entry: Int?, heard total: Int) {
        guard entry != current else { return }
        before = finished == current ? current : nil
        if let entry, let current, entry == current + 1 { readsOn = true }
        if entry == nil || entry != place?.entry && entry != current.flatMap(next) { ignore = total; place = nil }
        current = entry
        finished = nil
        elsewhere = nil
        cameUp = total
    }

    /// Takes the last words heard and says which entry should be up, when that is not the one that is.
    mutating func hear(_ heard: [String], total: Int) -> Move? {
        guard !heard.isEmpty, !script.isEmpty else { return nil }
        // The engine took back words it had given.
        ignore = min(ignore, total)
        if total + 12 < cameUp { cameUp = total }
        let words = Array(heard.suffix(min(style == .points ? 24 : 12, total - ignore)))
        guard !words.isEmpty else { return nil }
        let found = matches(words)
        guard !found.isEmpty else { return nil }
        guard style == .points else { return follow(found, words: words, total: total) }
        if let current, entries[current].isRead {
            let read = found.filter { entries[script[$0.position].entry].isRead && $0.heard >= words.count - 3 }
            if !read.isEmpty, let move = follow(read, words: words, total: total) { return move }
            // Where the voice is in the verse is known by now, and a point can still be talked about.
            return point(found.filter { !entries[script[$0.position].entry].isRead }, total: total)
        }
        return point(found, total: total)
    }

    // MARK: Songs and readings

    private mutating func follow(_ found: [Match], words: [String], total: Int) -> Move? {
        // Where the voice probably is: near where it was, then the start of what follows, then anywhere else.
        func expected(_ match: Match) -> Double {
            let at = script[match.position]
            guard let current else { return at.index < 8 ? 0.6 : 0 }
            let from = place?.entry ?? current, word = place?.word ?? 0
            // A voice goes on from where it was by about as many words as have been heard since. An engine that takes a
            // word back puts it a little before that.
            let ahead = match.position - starts[from] - word, since = place == nil ? 0 : max(0, total - placedAt)
            if entries[at.entry].inOrder, (-6...since + 4).contains(ahead) { return 2.0 - 0.015 * Double(abs(ahead - since)) }
            if at.entry == from { return at.index + 1 >= word ? 1.8 : 0.9 }
            // Others often sing the end of a slide, so the leader's next words are the start of the next one.
            if at.entry == next(after: from) { return at.index < 4 && (finished == from || word * 3 >= entries[from].words.count * 2) ? 1.9 : 1.1 }
            if at.entry == current || at.entry == next(after: current) { return 1.1 }
            if entries[at.entry].section == entries[current].section { return 0.7 }
            if let before, entries[at.entry].section == entries[before].section { return 0.8 }
            // Of two places with the same words, the one coming sooner.
            let later = at.entry > current ? Double(at.entry - current) : Double(entries.count + current - at.entry)
            return 0.4 - 0.3 * later / Double(entries.count * 2) - (entries[at.entry].inOrder ? 0 : 0.05)
        }
        guard var best = found.max(by: { $0.evidence + expected($0) < $1.evidence + expected($1) }) else { return nil }
        // Singers change a word or two, which can make a line match a later section better. When most of it is also in
        // what comes next, that is where they are, and half of it is enough on the slide they are on.
        if let current, entries[current].inOrder {
            let near = max(0, min(place?.entry ?? current, current) - 1)...current + 2
            if !near.contains(script[best.position].entry),
               let here = found.filter({ near.contains(script[$0.position].entry) && entries[script[$0.position].entry].inOrder }).max(by: { $0.evidence + expected($0) < $1.evidence + expected($1) }),
               here.evidence >= max(1.7, best.evidence * (script[here.position].entry <= current ? 0.5 : 0.6)), entries[script[here.position].entry].words != entries[script[best.position].entry].words { best = here }
        }
        let at = script[best.position], was = place
        func put() {
            back = words.count - 1 - best.heard
            // A word heard again, or corrected by the engine, doesn't take the voice back a little.
            var word = max(at.index + 1, was?.entry == at.entry && at.index + 4 >= was!.word ? was!.word : 0)
            // "And the Lord is good", said in the middle of a verse, doesn't take the reader on to the next "the" in it.
            if entries[at.entry].isRead, let was, was.entry == at.entry, word > was.word + 2, HeardWords.common.contains(at.word) { word = was.word }
            place = Place(entry: at.entry, word: word, evidence: best.evidence, own: best.own)
            placedAt = total
        }
        guard let current else {
            guard best.evidence >= 1.6 else { return nil }
            put()
            return move(to: at.entry, .jump, best.evidence)
        }
        if at.entry == current || at.entry == next(after: current) { elsewhere = nil }
        if at.entry == current { put(); return ending(best, heard: words.count) }
        // The voice is finishing a slide it was on when the next went up.
        if let was, at.entry < current, was.entry < current, at.entry == was.entry && at.index + 4 >= was.word || at.entry == next(after: was.entry) { put(); return nil }
        // Anywhere else needs words that can't be the slide that is up, or the one the voice was on.
        let here = found.filter { script[$0.position].entry == current || script[$0.position].entry == was?.entry && at.entry != was?.entry }.map(\.evidence).max() ?? 0
        let isNext = at.entry == next(after: current)
        let need = isNext ? (finished == current ? 0.9 : 1.7) : 2.7
        // Singers put in a word of their own that another section has. Words that fit here nearly as well are sung here.
        guard best.evidence >= need, best.evidence > here + (isNext ? 0.2 : max(0.8, here * 0.4)) else { return ending(nil, heard: words.count) }
        // Verses often begin alike, so where nobody asked for the next one it takes a few words of its own. That goes for a
        // whole chapter, and for one verse, where the next isn't in the order at all.
        if !readsOn, at.entry == current + 1, best.own < min(3, weight(of: at.entry) * 0.6) { return nil }
        // A verse stays up until it is read. Verses often begin alike, readers say a line again, and a preacher talks between
        // the words. So the next one comes with its first words only when the reader is at the last few of this one, and
        // before that it takes a long run of its own. What was read of this verse doesn't count towards the next.
        if entries[current].isRead, isNext || at.entry == current + 1 {
            let isDone = place.map { $0.entry == current && $0.word + 4 >= entries[current].words.count } ?? false
            guard best.own >= (isDone && at.index < 6 ? 1.2 : min(4, weight(of: at.entry) * 0.7)) else { return ending(nil, heard: words.count) }
        }
        // An engine corrects itself by taking its last words back, and for a moment the slide before seems to be sung. It
        // is only when it is sung again, after this one came up.
        if at.entry < current, total - (words.count - 1 - best.heard) - cameUp < 3 { return nil }
        if !isNext {
            // Words of the slides before it don't say that the voice is on this one. Some of its own have to have been heard.
            guard best.own >= min(entries[current].isRead ? 3 : 2, weight(of: at.entry) * 0.6) else { return ending(nil, heard: words.count) }
            // Two different sections with the same line: wait for the words that tell them apart. When a few more have
            // come and still fit both, either has the words being sung, and the slide that is up doesn't.
            let rivals = found.filter { script[$0.position].entry != at.entry && $0.evidence > best.evidence - 0.5 }
            if rivals.contains(where: { entries[script[$0.position].entry].words != entries[at.entry].words && script[$0.position].entry != current }), best.evidence < 5 {
                if elsewhere == nil { elsewhere = total }
                guard total - elsewhere! >= 3 else { return nil }
            }
        }
        put()
        return move(to: at.entry, isNext ? .nextWords : .jump, best.evidence)
    }

    /// The next slide, once the last word of this one has been heard, or the one before it and then a word that was
    /// misheard.
    private mutating func ending(_ match: Match?, heard: Int) -> Move? {
        // A preacher stops to talk between two verses, so there the next one waits until it is read.
        guard readsOn, style == .words, let current, finished != current, let next = next(after: current), let place, place.entry == current else { return nil }
        let count = entries[current].words.count
        guard count > 0 else { return nil }
        // A slide of two or three words needs all of them. A longer one needs enough of its end.
        guard place.own >= min(1.8, weight(of: current) * 0.5) else { return nil }
        let last = place.word >= count
        let slipped = place.word == count - 1 && count > 3 && (match.map { heard - 1 - $0.heard >= 1 } ?? false)
        guard last || slipped else { return nil }
        finished = current
        return Move(entry: next, reason: .lastWord, evidence: place.evidence)
    }

    /// How many words are left on this slide, once there are four or fewer and the voice is plainly on it. An engine
    /// gives each word most of a second after it is said, so waiting for the last one is always late in a song. A verse
    /// waits for it, because a reader should never lose the words before they are read.
    var wordsLeft: Int? {
        guard readsOn, style == .words, let current, !entries[current].isRead, let place, place.entry == current, finished != current, next(after: current) != nil else { return nil }
        let left = entries[current].words.count - place.word
        return (1...4).contains(left) && place.word >= 4 && place.evidence >= 2.6 ? left : nil
    }

    /// The words of the slide that is up, when another follows it and this one hasn't been finished.
    var wordsToEnd: Int? {
        guard style == .words, let current, finished != current, next(after: current) != nil else { return nil }
        return entries[current].words.count
    }

    /// The song's own beat says this slide's line is over.
    mutating func finishOnTime() -> Move? {
        guard wordsToEnd != nil, let current, let next = next(after: current) else { return nil }
        finished = current
        return Move(entry: next, reason: .onTime, evidence: place?.evidence ?? 0)
    }

    /// Finishes the slide because its last word's time has passed.
    mutating func finishByPace() -> Move? {
        guard wordsLeft != nil, let current, let next = next(after: current) else { return nil }
        finished = current
        return Move(entry: next, reason: .lastWord, evidence: place?.evidence ?? 0)
    }

    private mutating func move(to entry: Int, _ reason: Move.Reason, _ evidence: Double) -> Move? {
        finished = nil
        return entry == current ? nil : Move(entry: entry, reason: reason, evidence: evidence)
    }

    private func next(after entry: Int) -> Int? {
        entries.indices.contains(entry + 1) && entries[entry].inOrder && entries[entry + 1].inOrder && (style == .words || entries[entry].isRead && entries[entry + 1].isRead) ? entry + 1 : nil
    }

    // MARK: Talk between the words

    /// Which of the heard words are the song's own. Two in a row that stand together in it are, so what a leader says
    /// between the lines is left over.
    func sung(_ words: [String]) -> [Bool] {
        var result = [Bool](repeating: false, count: words.count)
        for h in words.indices.dropLast() {
            for s in script.indices.dropLast() where HeardWords.likeness(words[h], script[s].word) > 0 && HeardWords.likeness(words[h + 1], script[s + 1].word) > 0 {
                result[h] = true
                result[h + 1] = true
                break
            }
        }
        return result
    }

    /// The first slide of the section an entry is in.
    func start(of entry: Int) -> Int {
        var first = entry
        while first > 0, entries[first - 1].section == entries[entry].section { first -= 1 }
        return first
    }

    /// The start of the next section where it is this one again. Songs are often written out as they are sung, with each
    /// repeat in its place, so a leader who asks for one more time means that one and not the one just sung.
    func again(after entry: Int) -> Int? {
        guard let next = entries.indices.first(where: { $0 > entry && entries[$0].section != entries[entry].section }) else { return nil }
        func words(_ entry: Int) -> [String: Int] { entries.filter { $0.section == entries[entry].section }.flatMap(\.words).reduce(into: [:]) { $0[HeardWords.stem($1), default: 0] += 1 } }
        func kind(_ entry: Int) -> String { entries[entry].name.lowercased().filter(\.isLetter) }
        let here = words(entry), there = words(next), least = min(here.values.reduce(0, +), there.values.reduce(0, +))
        let shared = here.reduce(0) { $0 + min($1.value, there[$1.key] ?? 0) }
        // Choruses sung over again change some words. Two verses share few, however they are named.
        return least > 0 && Double(shared) >= Double(least) * (kind(entry) == kind(next) ? 0.5 : 0.7) ? next : nil
    }

    /// The next time a section comes, or the first where it doesn't come again.
    func entry(named name: String, after entry: Int) -> Int? {
        let starts = entries.indices.filter { entries[$0].name.caseInsensitiveCompare(name) == .orderedSame && start(of: $0) == $0 }
        return starts.first { $0 > entry && entries[$0].inOrder } ?? starts.first
    }

    // MARK: Points

    private mutating func point(_ found: [Match], total: Int) -> Move? {
        var best: [Int: Double] = [:]
        for match in found { best[script[match.position].entry] = max(best[script[match.position].entry] ?? 0, match.evidence) }
        let ranked = best.sorted { $0.value > $1.value }
        guard let top = ranked.first else { return nil }
        // Most of a short point's words, or a good run of a long one.
        let own = entries[top.key].words.reduce(0.0) { $0 + (HeardWords.common.contains($1) ? 0.4 : 1) }
        guard top.value >= max(1.5, min(own * 0.6, 4.5)), top.value > (ranked.dropFirst().first?.value ?? 0) + 0.6 else { return nil }
        place = Place(entry: top.key, word: 0, evidence: top.value)
        placedAt = total
        guard top.key != current, !shown.contains(entries[top.key].slideID) else { return nil }
        return Move(entry: top.key, reason: .jump, evidence: top.value)
    }

    // MARK: Matching

    struct Match { let position: Int; let heard: Int; let evidence: Double; let own: Double }

    /// Lines the heard words up against every place in the script, allowing missed, extra and misheard words, and
    /// gives the places whose last heard word is one of the last two or three.
    private func matches(_ words: [String]) -> [Match] {
        let recent = words.count - (style == .points ? words.count : 3)
        var above = [Double](repeating: 0, count: script.count + 1), ownAbove = above
        var best: [Int: Match] = [:]
        for (h, word) in words.enumerated() {
            var row = [Double](repeating: 0, count: script.count + 1), own = row
            for s in script.indices {
                let like = HeardWords.likeness(word, script[s].word), isFirst = script[s].index == 0
                let along = like > 0 ? above[s] + like * script[s].weight : 0
                row[s + 1] = max(along, above[s + 1] - 0.35, row[s] - 0.3, 0)
                if row[s + 1] > 0 {
                    own[s + 1] = row[s + 1] == along ? (isFirst ? 0 : ownAbove[s]) + like * script[s].weight : row[s + 1] == above[s + 1] - 0.35 ? ownAbove[s + 1] : isFirst ? 0 : own[s]
                }
                if like > 0, h >= recent, along > 0.7, along >= row[s + 1], along > (best[s]?.evidence ?? 0) {
                    best[s] = Match(position: s, heard: h, evidence: along, own: own[s + 1])
                }
            }
            above = row
            ownAbove = own
        }
        // In the song's order, so the same words always give the same place.
        return best.values.sorted { $0.position < $1.position }
    }
}

extension PlaceFinder {
    /// The same, knowing which slides are Bible verses. The reference written under a verse isn't read with it: "Psalm 92:1"
    /// said out loud would otherwise be the end of its slide.
    static func entries(of item: ServiceItem, books: [SpokenReference.Book]) -> [Entry] {
        var entries = entries(of: item)
        guard item.kind != .song else { return entries }
        for index in entries.indices {
            guard let slide = item.slides.first(where: { $0.id == entries[index].slideID }), !SpokenReference.all(in: HeardWords.split(slide.label), books: books).isEmpty else { continue }
            let lines = slide.text.split(whereSeparator: \.isNewline).map { HeardWords.split(String($0)) }
            let own = lines.filter { line in SpokenReference.all(in: line, books: books).first.map { line.count > $0.words.count + 3 } ?? true }
            let words = HeardWords.normalized(own.flatMap { $0 }).filter { Int($0) == nil }
            guard words.count >= 6 else { continue }
            entries[index].words = words
            entries[index].isRead = true
        }
        return entries
    }

    /// A presentation in the order it plays, then the sections its arrangement leaves out.
    static func entries(of item: ServiceItem) -> [Entry] {
        var result: [Entry] = []
        for slide in item.arrangedSlides {
            let source = item.slides[slide.slideIndex]
            guard !source.isDisabled else { continue }
            // A song without sections usually has them as its slides' labels, such as Verse 1.
            let name = item.sections?.first { $0.id == source.groupID }?.name ?? (item.sections?.isEmpty ?? true ? source.label : "")
            result.append(Entry(slideID: source.id, occurrence: slide.occurrence, section: "\(source.groupID ?? name)#\(slide.passIndex ?? -1)", name: name,
                                words: HeardWords.normalized(source.text), text: source.text, inOrder: !slide.leftOut))
        }
        return result
    }
}
