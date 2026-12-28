import Foundation

/// Spots what may be starting, with plain rules that take no time: a title said out loud, a prayer that begins or ends,
/// and which slide of the service has a verse on it. Something plain is done at once. For anything else the AI is asked
/// one short question about that part alone, which is far quicker than asking it to work everything out.
struct ServiceCues {
    /// Something the service can go to: the first slide of an item, or a later slide of one that is talked through.
    struct Stop: Equatable {
        let item: Int
        let itemID: String
        let slideID: String
        let title: String
        /// The words that name it, and the ones among them that say something.
        let name: [String]
        /// Its parts, where it has a dash or a colon: "Testimony — Still Here" may be said by either.
        var pieces: [[String]] = []
        let telling: Set<String>
        let nature: DirectorTalk.Moment.Nature
        let isFirst: Bool
        let isAnnouncement: Bool
        var reference: SpokenReference?
    }

    struct Cue: Equatable {
        /// `words` is an item's own first words, such as a song nobody announced.
        enum Kind: Equatable { case title, prayer, afterPrayer, words(String) }
        let stop: Stop
        let kind: Kind
        /// Plain enough to act on without asking. Otherwise the AI is asked, and without one it is offered.
        let isPlain: Bool
        let why: String
        var action: DirectorAction { .place(itemID: stop.itemID, slideID: stop.slideID, title: stop.title) }
    }

    let stops: [Stop]

    init(_ items: [ServiceItem] = [], books: [SpokenReference.Book] = []) {
        stops = items.enumerated().flatMap { index, item -> [Stop] in
            let slides = item.slides.filter { !$0.isDisabled }, isTalked = item.kind == .message || item.kind == .announcement
            let nature = DirectorTalk.plainNature(item)
            return slides.enumerated().compactMap { place, slide -> Stop? in
                let reference = item.kind == .song ? nil : SpokenReference.all(in: HeardWords.split(slide.label), books: books).first
                guard place == 0 || isTalked || reference != nil else { return nil }
                let label = Self.isNamed(slide.label) ? slide.label : ""
                // An item of one slide is called by its title, and a slide among many by its own.
                let title = slides.count > 1 && isTalked && !label.isEmpty ? label : place == 0 ? item.title : label
                let name = Self.words(reference == nil ? title : "")
                return Stop(item: index, itemID: item.id, slideID: slide.id, title: title.isEmpty ? item.title : title, name: name,
                            pieces: reference == nil ? Self.pieces(title) : [], telling: Set(name.filter { !HeardWords.common.contains($0) }.map(HeardWords.stem)), nature: reference != nil ? .reading : DirectorTalk.plainNature(named: title) ?? nature ?? .other, isFirst: place == 0, isAnnouncement: item.kind == .announcement, reference: reference)
            }
        }
    }

    /// A slide marked Title is the one the item's own title is on.
    private static func isNamed(_ label: String) -> Bool { !label.isEmpty && !["slide", "title", "title slide"].contains(label.lowercased()) && !SlidePictures.isFileName(label) }

    /// A title as it would be said: "Point 2 — Grace" is said "grace".
    private static func words(_ title: String) -> [String] {
        var words = HeardWords.normalized(title)
        if ["point", "part", "number"].contains(words.first ?? ""), words.count > 2, SpokenReference.number(words, 1) != nil { words.removeFirst(2) }
        return words
    }

    private static func pieces(_ title: String) -> [[String]] {
        let parts = title.replacingOccurrences(of: " – ", with: "—").replacingOccurrences(of: " - ", with: "—").replacingOccurrences(of: ": ", with: "—").split(separator: "—").map { words(String($0)) }
        return parts.count > 1 ? parts.filter { !$0.isEmpty && !["point", "part", "number"].contains($0[0]) && $0 != ["live"] } : []
    }

    /// The slide of the service with a verse on it, the one still to come first.
    func stop(for reference: SpokenReference, shown: Set<String>) -> Stop? {
        let same = stops.filter { stop in
            guard let on = stop.reference, on.book == reference.book, on.chapter == reference.chapter else { return false }
            guard let verse = reference.verse else { return true }
            return (on.verse ?? 1)...max(on.verse ?? 1, on.endVerse ?? on.verse ?? 1) ~= verse
        }
        return same.first { !shown.contains($0.slideID) } ?? same.first
    }

    /// What the last words may be starting. `shown` is every slide that has been up, so words said all through a service
    /// don't take it back to where it has been.
    /// `itemID` finds the place from the later slides of a song or reading, and `hasEnded` is when the amen of the prayer
    /// that is up was heard.
    func cue(in heard: [String], at slideID: String?, item itemID: String? = nil, shown: Set<String>, hasEnded: Bool = false) -> Cue? {
        let words = HeardWords.normalized(heard)
        guard let now = stops.firstIndex(where: { $0.slideID == slideID }) ?? stops.lastIndex(where: { $0.itemID == itemID }) else {
            // Nothing is up yet, as when a service begins. A prayer near the start is the one being prayed.
            guard slideID == nil, itemID == nil, PrayerWatch.signs(in: Array(words.suffix(30))) >= 2,
                  let stop = stops.first(where: { $0.nature == .prayer && $0.item < 5 && !shown.contains($0.slideID) }) else { return nil }
            return Cue(stop: stop, kind: .prayer, isPlain: true, why: "a prayer began")
        }
        let here = stops[now]
        if here.nature == .prayer {
            // Nothing said to God is a direction. The part after it starts once it has ended.
            guard let after = PrayerWatch.after(words) ?? (hasEnded ? words : nil), after.count >= 4 else { return nil }
            // What comes next was named, such as "go in peace", so there is nothing to ask.
            if let named = title(in: Array(after.suffix(16)), now: now, shown: shown, isOver: true), named.isPlain { return named }
            if let next = stops.dropFirst(now + 1).first(where: { !shown.contains($0.slideID) }), next.nature != .song, next.nature != .reading, next.nature != .prayer, next.nature != .sermon {
                // Once people are talking to each other again the prayer is over, whatever a small AI makes of it.
                return Cue(stop: next, kind: .afterPrayer, isPlain: after.count >= 6 && PrayerWatch.signs(in: Array(after.suffix(14))) == 0, why: "the prayer ended")
            }
            if let named = title(in: Array(after.suffix(16)), now: now, shown: shown) { return named }
            // Preaching has begun, before its title is given.
            if let next = stops.dropFirst(now + 1).first(where: { $0.isFirst }), next.nature == .sermon, !shown.contains(next.slideID), Self.preaches.contains(where: { Self.has($0, in: Array(after.suffix(14))) }) {
                return Cue(stop: next, kind: .afterPrayer, isPlain: true, why: "the sermon began")
            }
            return nil
        }
        if let named = title(in: Array(words.suffix(16)), now: now, shown: shown) { return named }
        guard PrayerWatch.signs(in: Array(words.suffix(30))) >= 3 else { return nil }
        func isNear(_ stop: Stop) -> Bool { stop.item == here.item || (stop.item - here.item == 1) || (-2 ... -1 ~= stop.item - here.item && stop.isFirst) }
        let near = stops.enumerated().filter { $0.offset != now && $0.element.nature == .prayer && !shown.contains($0.element.slideID) && isNear($0.element) && ($0.offset > now || $0.element.item != here.item) }
        // The one to come before one that was passed over.
        guard let stop = (near.first { $0.offset > now } ?? near.last)?.element else { return nil }
        return Cue(stop: stop, kind: .prayer, isPlain: false, why: "a prayer began")
    }

    /// The words without the titles that have been up already. A preacher says the sermon's title all through it, and a
    /// song that has it as a line hasn't started because of that.
    func withoutShownTitles(_ heard: [String], shown: Set<String>) -> [String] {
        var words = HeardWords.normalized(heard)
        for stop in stops where stop.name.count >= 3 && shown.contains(stop.slideID) {
            while let start = words.indices.dropLast(stop.name.count - 1).first(where: { start in zip(words[start...], stop.name).allSatisfy { HeardWords.likeness($0, $1) >= 0.7 } }) { words.removeSubrange(start..<start + stop.name.count) }
        }
        return words
    }

    // MARK: Titles

    private func title(in words: [String], now: Int, shown: Set<String>, isOver: Bool = false) -> Cue? {
        let here = stops[now], words = withoutShownTitles(words, shown: shown.union(stops[..<now].filter { $0.itemID == stops[now].itemID }.map(\.slideID))), said = Set(words.map(HeardWords.stem))
        var best: (cue: Cue, weight: Int)?
        for (index, stop) in stops.enumerated() where index != now && !shown.contains(stop.slideID) && !stop.telling.isEmpty {
            let ahead = stop.item - here.item
            // Ahead in this item or the next few, or an announcement, which can come at any time.
            guard ahead == 0 ? index > now : (1...3 ~= ahead && stop.isFirst) || (stop.isAnnouncement && here.nature == .other) || (-1 == ahead && stop.isFirst) else { continue }
            let saidPieces = stop.pieces.filter { Self.contains(words, $0) }
            let isWhole = Self.contains(words, stop.name) || Self.spans(words, stop) || (!stop.pieces.isEmpty && saidPieces.count == stop.pieces.count)
            let isNext = index == now + 1 || (ahead == 1 && stop.isFirst)
            let isPiece = saidPieces.contains { $0.count > 2 || (isNext && $0.joined().count >= 5) }
            guard isWhole ? stop.name.count > 1 || isNext : isPiece || (stop.telling.count > 1 && stop.telling.isSubset(of: said)) else { continue }
            let isStarted = isNext && stop.name.count >= 3 && (isOver || (stop.telling.count > 1 && Self.starts.contains { Self.has($0, in: words) }))
            // "My message is called" and the title is the sermon, whatever was to come before it.
            let isNamed = stop.nature == .sermon && ahead > 0 && stop.name.count > 1 && Self.names.contains { Self.has($0, in: words) }
            let isPlain = isWhole && (isStarted || isNamed || (ahead == 0 ? stop.telling.count > 1 : isNext && (stop.name.count >= 4 || stop.pieces.count > 1 || (stop.telling.contains("welcom") && Self.greetings.contains { Self.has($0, in: words) }))))
            // Only what was said counts, so of a sermon and a song by the same name the nearer one wins.
            let weight = stop.telling.intersection(said).count * 2 + (isWhole ? 2 : 0) + (isNext ? 1 : 0)
            if weight > best?.weight ?? 0 { best = (Cue(stop: stop, kind: .title, isPlain: isPlain, why: "its title was said"), weight) }
        }
        return best?.cue
    }

    /// Whether a title was said word for word, allowing for small slips of hearing.
    private static func contains(_ words: [String], _ title: [String]) -> Bool {
        guard !title.isEmpty, words.count >= title.count else { return false }
        return (0...words.count - title.count).contains { start in zip(words[start...], title).allSatisfy { HeardWords.likeness($0, $1) >= 0.7 } }
    }

    /// Whether a title's telling words were all said in their order with a small word or two between them, such as "our
    /// tithes and our offering".
    private static func spans(_ words: [String], _ stop: Stop) -> Bool {
        let wanted = stop.name.map(HeardWords.stem).filter(stop.telling.contains)
        guard wanted.count > 1 else { return false }
        let said = words.map(HeardWords.stem)
        return said.indices.contains { start in
            guard said[start] == wanted[0] else { return false }
            var next = 0
            for word in said[start..<min(said.count, start + stop.name.count + 2)] where next < wanted.count && word == wanted[next] { next += 1 }
            return next == wanted.count
        }
    }

    // MARK: Phrases

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }
    private static func has(_ phrase: [String], in words: [String]) -> Bool { PrayerWatch.has(phrase, in: words) }
    private static let greetings = phrases(["welcome to", "welcome everyone", "welcome everybody", "welcome you", "welcome our"])
    private static let starts = phrases(["now", "going to", "time for", "time to", "get ready", "let us"])
    private static let names = phrases(["message is", "message called", "message entitled", "message titled", "subject is", "topic is", "title is", "title of", "talk about", "preach about", "talk to you about", "with the message"])
    private static let preaches = phrases(["want to preach", "going to preach", "preach from", "preach about", "sermonic", "our theme", "my theme", "our subject", "my subject", "our topic", "my topic", "title of", "message today", "message this morning"])
}
