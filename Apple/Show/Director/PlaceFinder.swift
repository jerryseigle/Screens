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
        /// A verse among a sermon's points, which is read word for word where they are talked about.
        var isRead = false
    }

    struct Place: Equatable {
        let entry: Int
        /// Words of the entry that have been heard, counting to the last one heard.
        let word: Int
        /// Matched words behind it, weighted, so a rare word counts more than "the".
        let evidence: Double
    }

    struct Move: Equatable {
        enum Reason: String { case lastWord = "last_word", nextWords = "next_words", onTime = "on_time", jump }
        let entry: Int
        let reason: Reason
        let evidence: Double
    }

    let style: Style
    let entries: [Entry]
    /// Slides that have been up. A point made once isn't gone back to because its words are said again.
    var shown: Set<String> = []
    private let script: [(word: String, entry: Int, index: Int, weight: Double)]
    /// The entry that is up.
    private(set) var current: Int?
    private(set) var place: Place?
    /// How many words before the newest one the last of its own was, for the time it was sung.
    private(set) var back = 0
    /// The entry before it, when its last word led here, as a section sung again is usually the one just sung.
    private var before: Int?
    /// The last word's slide change is made once, then waits for the voice to move on.
    private var finished: Int?
    /// Words heard before the current entry's own, which can't move it back to the one before.
    private var ignore = 0
    /// Where the words of the entry being moved to begin.
    private var opening: (entry: Int, ignore: Int, place: Place?)?

    init(style: Style, entries: [Entry], current: Int? = nil) {
        self.style = style
        self.entries = entries
        self.current = current
        var counts: [String: Int] = [:]
        for word in entries.flatMap(\.words) { counts[word, default: 0] += 1 }
        script = entries.enumerated().flatMap { entry, value in
            value.words.enumerated().map { index, word in
                (word, entry, index, HeardWords.common.contains(word) ? 0.4 : 1 / (1 + 0.12 * log2(Double(counts[word] ?? 1))))
            }
        }
    }

    /// The operator, or anything else, put another slide up. Following carries on from there.
    mutating func moved(to entry: Int?, heard total: Int) {
        guard entry != current else { return }
        before = finished == current ? current : nil
        current = entry
        finished = nil
        if let opening, opening.entry == entry { ignore = opening.ignore; place = opening.place }
        else { ignore = total; place = nil }
        opening = nil
    }

    /// Takes the last words heard and says which entry should be up, when that is not the one that is.
    mutating func hear(_ heard: [String], total: Int) -> Move? {
        guard !heard.isEmpty, !script.isEmpty else { return nil }
        // The engine took back words it had given.
        ignore = min(ignore, total)
        let words = Array(heard.suffix(min(style == .points ? 24 : 12, total - ignore)))
        guard !words.isEmpty else { return nil }
        let found = matches(words)
        guard !found.isEmpty else { return nil }
        guard style == .points else { return follow(found, words: words, total: total) }
        if let current, entries[current].isRead {
            let read = found.filter { entries[script[$0.position].entry].isRead && $0.heard >= words.count - 3 }
            if !read.isEmpty, let move = follow(read, words: words, total: total) { return move }
        }
        return point(found, total: total)
    }

    // MARK: Songs and readings

    private mutating func follow(_ found: [Match], words: [String], total: Int) -> Move? {
        let fresh = total - ignore
        // Where the voice probably is: near where it was, then the start of what follows, then anywhere else.
        func expected(_ match: Match) -> Double {
            guard let current else { return script[match.position].index < 8 ? 0.6 : 0 }
            let at = script[match.position]
            if at.entry == current { return place.map { at.index + 1 >= $0.word - 2 } ?? true ? 2.0 - 0.015 * Double(abs(at.index - (place?.word ?? 0))) : 0.9 }
            if at.entry == next(after: current) { return finished == current || (place?.word ?? 0) * 3 >= entries[current].words.count * 2 ? 1.9 : 1.1 }
            if entries[at.entry].section == entries[current].section { return 0.7 }
            if let before, entries[at.entry].section == entries[before].section { return 0.8 }
            // Of two places with the same words, the one coming sooner.
            let ahead = at.entry > current ? Double(at.entry - current) : Double(entries.count + current - at.entry)
            return 0.4 - 0.3 * ahead / Double(entries.count * 2) - (entries[at.entry].inOrder ? 0 : 0.05)
        }
        guard var best = found.max(by: { $0.evidence + expected($0) < $1.evidence + expected($1) }) else { return nil }
        // Singers change a word or two, which can make a line match a later section better. When most of it is also in
        // what comes next, that is where they are.
        if let current, entries[current].inOrder, !(current...current + 2).contains(script[best.position].entry),
           let near = found.filter({ (current...current + 2).contains(script[$0.position].entry) && entries[script[$0.position].entry].inOrder }).max(by: { $0.evidence < $1.evidence }),
           near.evidence >= max(1.7, best.evidence * 0.6), entries[script[near.position].entry].words != entries[script[best.position].entry].words { best = near }
        let at = script[best.position]
        back = words.count - 1 - best.heard
        guard let current else {
            guard best.evidence >= 1.6 else { return nil }
            place = Place(entry: at.entry, word: at.index + 1, evidence: best.evidence)
            return move(to: at.entry, .jump, best.evidence, total: total)
        }
        if at.entry == current {
            // Only words heard since this slide came up can finish it.
            guard fresh > 0 else { return nil }
            place = Place(entry: current, word: max(at.index + 1, place?.entry == current && at.index + 4 >= place!.word ? place!.word : 0), evidence: best.evidence)
            return ending(best, heard: words.count, fresh: fresh)
        }
        // Anywhere else needs words that can't be the slide that is up.
        let here = found.filter { script[$0.position].entry == current }.map(\.evidence).max() ?? 0
        let isNext = at.entry == next(after: current)
        let need = isNext ? (finished == current ? 0.9 : 1.7) : 2.7
        guard best.evidence >= need, best.evidence > here + (isNext ? 0.2 : 0.8) else { return ending(nil, heard: words.count, fresh: fresh) }
        if !isNext {
            // Two different sections with the same line: wait for the words that tell them apart.
            let rivals = found.filter { script[$0.position].entry != at.entry && $0.evidence > best.evidence - 0.5 }
            if rivals.contains(where: { entries[script[$0.position].entry].words != entries[at.entry].words && script[$0.position].entry != current }), best.evidence < 5 { return nil }
        }
        place = Place(entry: at.entry, word: at.index + 1, evidence: best.evidence)
        return move(to: at.entry, isNext ? .nextWords : .jump, best.evidence, total: total)
    }

    /// The next slide, once the last word of this one has been heard, or the one before it and then a word that was
    /// misheard.
    private mutating func ending(_ match: Match?, heard: Int, fresh: Int) -> Move? {
        guard let current, finished != current, let next = next(after: current), let place, place.entry == current else { return nil }
        let count = entries[current].words.count
        guard count > 0 else { return nil }
        // A slide of two or three words needs all of them. A longer one needs enough of its end.
        guard place.evidence >= min(1.8, Double(count) * 0.5), fresh >= min(count, 3) - 1 else { return nil }
        let last = place.word >= count
        let slipped = place.word == count - 1 && count > 3 && (match.map { heard - 1 - $0.heard >= 1 } ?? false)
        guard last || slipped else { return nil }
        finished = current
        return Move(entry: next, reason: .lastWord, evidence: place.evidence)
    }

    /// How many words are left on this slide, once there are four or fewer and the voice is plainly on it. An engine
    /// gives each word most of a second after it is said, so waiting for the last one is always late.
    var wordsLeft: Int? {
        guard style == .words || current.map({ entries[$0].isRead }) == true, let current, let place, place.entry == current, finished != current, next(after: current) != nil else { return nil }
        let left = entries[current].words.count - place.word
        return (1...4).contains(left) && place.word >= 4 && place.evidence >= 2.6 ? left : nil
    }

    /// The words of the slide that is up, when another follows it and this one hasn't been finished.
    var wordsToEnd: Int? {
        guard style == .words, let current, finished != current, next(after: current) != nil else { return nil }
        return entries[current].words.count
    }

    /// Words up to here were sung before the slide that is up began, so they aren't its own.
    mutating func skip(to total: Int) { ignore = max(ignore, total) }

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

    private mutating func move(to entry: Int, _ reason: Move.Reason, _ evidence: Double, total: Int) -> Move? {
        finished = nil
        guard entry != current else { return nil }
        opening = (entry, max(ignore, total - (place?.word ?? 0)), place)
        return Move(entry: entry, reason: reason, evidence: evidence)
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
        guard top.key != current, !shown.contains(entries[top.key].slideID) else { return nil }
        opening = (top.key, total, place)
        return Move(entry: top.key, reason: .jump, evidence: top.value)
    }

    // MARK: Matching

    struct Match { let position: Int; let heard: Int; let evidence: Double }

    /// Lines the heard words up against every place in the script, allowing missed, extra and misheard words, and
    /// gives the places whose last heard word is one of the last two or three.
    private func matches(_ words: [String]) -> [Match] {
        let recent = words.count - (style == .points ? words.count : 3)
        var above = [Double](repeating: 0, count: script.count + 1)
        var best: [Int: Match] = [:]
        for (h, word) in words.enumerated() {
            var row = [Double](repeating: 0, count: script.count + 1)
            for s in script.indices {
                let like = HeardWords.likeness(word, script[s].word)
                let along = like > 0 ? above[s] + like * script[s].weight : 0
                row[s + 1] = max(along, above[s + 1] - 0.35, row[s] - 0.3, 0)
                if like > 0, h >= recent, along > 0.7, along >= row[s + 1], along > (best[s]?.evidence ?? 0) {
                    best[s] = Match(position: s, heard: h, evidence: along)
                }
            }
            above = row
        }
        return Array(best.values)
    }
}

extension PlaceFinder {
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
