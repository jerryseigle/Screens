import Foundation

/// Keeps time with a song. A listening engine gives sung words late and mishears many, so waiting to hear the end of a
/// slide is always late. A band is steady, though: lines take about as long as each other. The words that are heard say
/// where the voice is, and the time between them says when this slide's line ends and the next one's begins.
///
/// A slide that changes before its words were sung is worse than one a moment late. So the beat is only trusted once two
/// lines took about as long as each other, and it never goes ahead of words that are plainly still to come.
struct SongPace {
    private struct Start { let entry: Int; let at: Date }

    /// How many lines each slide has, because one with a single line takes half as long as one with two.
    private let lines: [Int]

    /// The slide that is up, and when its words were sung, by how many of them had been.
    private var entry: Int?
    private var heard: [(word: Int, at: Date)] = []
    private(set) var start: Date?
    /// The last slide whose own words were heard.
    private var last: Start?
    /// How long the last lines took, the newest last, from when one slide's words began to when the next one's did.
    private var lengths: [Double] = []
    /// Seconds for each word on the last slides.
    private var gaps: [Double] = []
    /// Slides put up on time alone since a word of the song was heard.
    private(set) var unheard = 0

    init(lines: [Int] = []) { self.lines = lines.map { max(1, $0) } }

    private func lines(_ entry: Int) -> Double { lines.indices.contains(entry) ? Double(lines[entry]) : 1 }

    /// Seconds the slide that is up should take, once two of the last lines took about as long as each other. One that was
    /// measured wrong, or had a pause in it, stands alone and is left out.
    var length: Double? { entry.flatMap { entry in line.map { $0 * lines(entry) } } }

    /// The same for one line.
    private var line: Double? {
        let alike = lengths.reversed().map { one in lengths.filter { abs($0 - one) <= one * 0.22 } }
        guard let best = alike.max(by: { $0.count < $1.count }), best.count >= 2 else { return nil }
        return Self.middle(best)
    }

    private static func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    /// Another slide is up. When time put it there it began just then, and otherwise its words will say.
    mutating func moved(to next: Int?, at now: Date, onTime: Bool) {
        guard next != entry else { return }
        settle()
        // Its line begins when this one's was to end, when that is about now. Its own words will say better.
        var expected = now
        if let start, let length, let entry, next == entry + 1 {
            let end = start.addingTimeInterval(length)
            if abs(end.timeIntervalSince(now)) < length * 0.5 { expected = end }
        }
        // A leader who goes somewhere else in the song breaks the line of slides, but not the beat.
        if let next, let last, next <= last.entry { self.last = nil }
        entry = next
        heard = []
        start = onTime || length != nil ? expected : nil
        if onTime { unheard += 1 }
    }

    /// `word` of the slide's `count` words had been sung at this time.
    mutating func heard(_ entry: Int, word: Int, of count: Int, at time: Date) {
        guard entry == self.entry, count > 0, heard.last.map({ time > $0.at && word > $0.word }) ?? true else { return }
        heard.append((word, time))
        unheard = 0
        // The first word heard says best when the line began, because a word held later on tells nothing about it.
        guard let first = heard.first, let gap = gap(count) else { return }
        start = first.at.addingTimeInterval(-Double(first.word) * gap)
    }

    /// The voice was still on an earlier slide at this time, with some of its words left. This one's line comes after them,
    /// and after any slides between.
    mutating func isBefore(_ earlier: Int, left: Int, at time: Date) {
        guard let entry, earlier < entry, heard.isEmpty, start != nil || length != nil else { return }
        let between = (earlier + 1..<entry).reduce(0) { $0 + lines($1) } * (line ?? 0)
        let end = time.addingTimeInterval(Double(max(0, left)) * (gaps.min() ?? 0.25) + between)
        if start.map({ $0 < end }) ?? true { start = end }
    }

    /// Seconds for each word of this slide: from its own words, or as on the last slides, or from the length of a line.
    private func gap(_ count: Int) -> Double? {
        if let first = heard.first, let last = heard.last, last.word - first.word >= 3 {
            let gap = last.at.timeIntervalSince(first.at) / Double(last.word - first.word)
            if (0.12...2.5).contains(gap) { return gap }
        }
        return gaps.isEmpty ? length.map { $0 * 0.8 / Double(count) } : gaps.sorted()[(gaps.count - 1) / 3]
    }

    /// When the next slide's line should begin, as far as the words so far and the beat can tell.
    func ends(_ count: Int) -> Date? {
        guard count > 0 else { return nil }
        // Where the voice has got to, the rest of the slide can't have been sung yet.
        let sung = heard.last.flatMap { last in gap(count).map { last.at.addingTimeInterval(Double(count - last.word) * $0) } }
        if let length, let start { return max(start.addingTimeInterval(length), sung ?? .distantPast, singing(count) ?? .distantPast) }
        // With no beat yet, a good part of the slide has to have been heard. Often others sing its end, which nobody hears.
        // Singers take a breath before the next line.
        guard let last = heard.last, last.word >= 4, last.word * 5 >= count * 2, let sung, let gap = gap(count) else { return nil }
        return sung.addingTimeInterval(gap * 1.5)
    }

    /// While the voice is in the middle of the slide its next word is only a moment away. Until it has had time to come,
    /// the line isn't over, however long the lines before it took.
    private func singing(_ count: Int) -> Date? {
        guard let last = heard.last, last.word < count - 1 else { return nil }
        return last.at.addingTimeInterval(2.3)
    }

    /// Learns how long a line and a word take from the slides whose words were heard.
    private mutating func settle() {
        if let first = heard.first, let last = heard.last, last.word - first.word >= 4 {
            let gap = last.at.timeIntervalSince(first.at) / Double(last.word - first.word)
            if (0.12...2.5).contains(gap) { gaps = Array((gaps + [gap]).suffix(5)) }
        }
        guard let entry, let start, !heard.isEmpty else { return }
        if let last, entry > last.entry, entry - last.entry <= 4 {
            let each = start.timeIntervalSince(last.at) / (last.entry..<entry).reduce(0) { $0 + lines($1) }
            if (0.8...30).contains(each) { lengths = Array((lengths + [each]).suffix(6)) }
        }
        last = Start(entry: entry, at: start)
    }
}
