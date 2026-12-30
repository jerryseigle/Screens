import Foundation

/// Everything in the service, read when Director turns on and again whenever the service changes: every item in its
/// order, and the words of every slide. A small AI can't be handed all of it with each question, so this finds the few
/// places the words just heard could be from, and the AI is told about those. It decides nothing by itself.
struct ServiceKnowledge {
    /// Somewhere in the service that has the words just heard.
    struct Place: Equatable {
        /// The part's number, as in DirectorTalk's list.
        let part: Int
        let slideID: String
        /// The words there, for the AI to compare.
        let line: String
        /// How many words match, where a rare word counts more than "the".
        let evidence: Double
    }

    let parts: [DirectorTalk.Moment.Part]
    private let words: [(word: String, part: Int, slide: Int)]
    private let slides: [(id: String, words: Range<Int>)]
    private let positions: [String: [Int]]
    private let weights: [String: Double]

    /// Said in every church all through a service, so they say little about where it is.
    private static let everywhere: Set<String> = ["lord", "god", "jesus", "christ", "praise", "holy", "amen", "hallelujah", "glory", "name", "father", "thank", "church", "love", "good", "come", "pray", "give", "know", "go"]

    init(_ items: [ServiceItem] = [], pictures: SlidePictures = SlidePictures()) {
        self.init(parts: items.enumerated().map { index, item in
            let first = item.slides.first { !$0.isDisabled && HeardWords.normalized($0.text).count >= 3 }.map { HeardWords.normalized($0.text).prefix(8).joined(separator: " ") }
            return .init(number: index + 1, title: item.title, kind: item.kind, firstWords: first ?? "", shows: first == nil ? item.slides.first { !$0.isDisabled }.flatMap(pictures.shows) ?? "" : "", note: HeardWords.split(item.notes ?? "").prefix(24).joined(separator: " "),
                         nature: DirectorTalk.plainNature(item))
        }, slides: items.enumerated().flatMap { index, item in item.slides.filter { !$0.isDisabled }.map { ($0.id, index + 1, HeardWords.normalized($0.text)) } })
    }

    init(parts: [DirectorTalk.Moment.Part], slides written: [(id: String, part: Int, words: [String])]) {
        var words: [(String, Int, Int)] = [], slides: [(String, Range<Int>)] = []
        for slide in written {
            let start = words.count
            words += slide.words.map { ($0, slide.part, slides.count) }
            slides.append((slide.id, start..<words.count))
        }
        self.parts = parts
        self.words = words
        self.slides = slides
        var positions: [String: [Int]] = [:]
        for (index, word) in words.enumerated() { positions[HeardWords.stem(word.0), default: []].append(index) }
        self.positions = positions
        weights = positions.reduce(into: [:]) { result, entry in
            let word = words[entry.value[0]].0
            result[entry.key] = HeardWords.common.contains(word) ? 0.3 : Self.everywhere.contains(word) ? 0.5 : 1 / (1 + 0.12 * log2(Double(entry.value.count)))
        }
    }

    /// The best place in each part but the one that is up, the likeliest first. Missed, extra and misheard words are
    /// allowed. A song says the same line in many places, so of slides that fit about as well it is the first.
    func places(of heard: [String], besides current: Int?) -> [Place] {
        struct Hit { let heard: Int, at: Int, first: Int, score: Double }
        var recent: [Hit] = [], best: [Int: [Int: Hit]] = [:]
        for (index, word) in heard.enumerated() {
            guard let key = known(word) else { continue }
            recent.removeAll { index - $0.heard > 3 }
            var hits: [Hit] = []
            for at in positions[key] ?? [] where words[at].part != current {
                let from = recent.filter { (1...3).contains(at - $0.at) && words[$0.at].part == words[at].part }
                    .max { $0.score - gap($0.heard, $0.at, index, at) < $1.score - gap($1.heard, $1.at, index, at) }
                let hit = Hit(heard: index, at: at, first: from?.first ?? at, score: (weights[key] ?? 0) + max(0, from.map { $0.score - gap($0.heard, $0.at, index, at) } ?? 0))
                hits.append(hit)
                if hit.score > best[words[at].part]?[words[at].slide]?.score ?? 0 { best[words[at].part, default: [:]][words[at].slide] = hit }
            }
            recent += hits
            func gap(_ h: Int, _ s: Int, _ nextH: Int, _ nextS: Int) -> Double { 0.3 * Double(nextH - h - 1 + nextS - s - 1) }
        }
        return best.compactMap { part, hits in
            let most = hits.values.map(\.score).max() ?? 0
            guard let hit = hits.filter({ $0.value.score >= most * 0.72 }).min(by: { $0.key < $1.key })?.value else { return nil }
            let slide = slides[words[hit.at].slide], line = max(slide.words.lowerBound, hit.first - 2)..<min(slide.words.upperBound, hit.at + 5)
            return Place(part: part, slideID: slide.id, line: words[line].map(\.word).joined(separator: " "), evidence: most)
        }.sorted { $0.evidence == $1.evidence ? $0.part < $1.part : $0.evidence > $1.evidence }
    }

    /// Whether a part is being sung or read from its very first word, five words in a row.
    func isOpening(_ part: DirectorTalk.Moment.Part, in heard: [String]) -> Bool {
        let first = part.firstWords.split(separator: " ").prefix(5).map { HeardWords.stem(String($0)) }, said = HeardWords.normalized(heard).map(HeardWords.stem)
        return first.count == 5 && said.count >= 5 && (0...(said.count - 5)).contains { Array(said[$0..<($0 + 5)]) == first }
    }

    /// Whether the words are a song's own, or call for it. People praise God and tell the church to stand and clap all
    /// through a service, and none of that has begun a song. `part` counts from 1.
    func isSung(_ part: Int, in said: [String]) -> Bool {
        let heard = HeardWords.normalized(said)
        if !Set(heard).isDisjoint(with: Self.songCalls) { return true }
        let title = parts.first { $0.number == part }.map { HeardWords.normalized(HeardWords.split($0.title)).filter { !HeardWords.common.contains($0) } } ?? []
        return !title.isEmpty && Set(title).isSubset(of: heard) || places(of: heard, besides: nil).contains { $0.part == part && $0.evidence >= 1.5 }
    }
    private static let songCalls: Set<String> = ["sing", "singing", "song", "songs", "choir", "band", "music", "singers"]

    /// The service's own word for one that was heard, or the nearest to it.
    private func known(_ word: String) -> String? {
        let stem = HeardWords.stem(word)
        if positions[stem] != nil { return stem }
        guard word.count >= 5, !HeardWords.common.contains(word) else { return nil }
        return positions.keys.filter { abs($0.count - stem.count) <= 2 && HeardWords.likeness(stem, $0) > 0 }.max { HeardWords.likeness(stem, $0) < HeardWords.likeness(stem, $1) }
    }
}

/// What has been happening, so Director can tell a sentence of prayer from a time of prayer. Kept in memory only.
struct ServiceMemory {
    private struct Read { let doing: DirectorTalk.Doing; let words: [String]; let at: Date }
    private var reads: [Read] = []

    mutating func add(_ doing: DirectorTalk.Doing, _ said: String, at now: Date) {
        reads = Array(reads.filter { now.timeIntervalSince($0.at) < 180 }.suffix(39)) + [Read(doing: doing, words: HeardWords.split(said), at: now)]
    }

    /// Another part is up, so what was said before it says nothing about whether the next has begun.
    mutating func moved() { reads = [] }

    /// The words of the song that is up were heard again, so what was said between them was only between them.
    mutating func sang() { reads = [] }

    /// What the speaker has been doing without a break, and for how many words.
    var lately: (doing: DirectorTalk.Doing, words: Int)? {
        guard let last = reads.last else { return nil }
        return (last.doing, reads.reversed().prefix { $0.doing == last.doing }.reduce(0) { $0 + $1.words.count })
    }

    /// The last words before the ones being read now.
    var before: String { reads.suffix(2).flatMap(\.words).suffix(16).joined(separator: " ") }
}
