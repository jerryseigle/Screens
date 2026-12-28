import Foundation

/// Keeps time with a song. A listening engine gives sung words late and mishears many, so waiting to hear the end of a
/// slide is always late. A band is steady, though: lines take about as long as each other. The words that are heard say
/// where the voice is, and the time between them says when this slide's line ends and the next one's begins.
struct SongPace {
    private struct Start { let entry: Int; let at: Date }

    /// The slide that is up, and where its words were heard, by how many of its words had been sung.
    private var entry: Int?
    private var heard: [(word: Int, at: Date)] = []
    private var start: Date?
    /// The last slide whose own words were heard.
    private var last: Start?
    /// How long the last lines took, from the start of one to the start of the next.
    private var lengths: [Double] = []
    /// Slides put up on time alone since a word of the song was heard.
    private(set) var unheard = 0

    /// Seconds from one slide to the next, once two starts are known.
    var length: Double? { lengths.isEmpty ? nil : lengths.sorted()[lengths.count / 2] }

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
        guard let gap = gap(count) else { return }
        // Each word heard says when the line began. The middle one of them is the safest.
        let starts = heard.map { $0.at.addingTimeInterval(-Double($0.word) * gap) }.sorted()
        start = starts[starts.count / 2]
    }

    /// Seconds for each word: from the length of the lines, or from this line's own words while that isn't known.
    private func gap(_ count: Int) -> Double? {
        if let length { return length * 0.8 / Double(count) }
        guard let first = heard.first, let last = heard.last, last.word - first.word >= 3 else { return nil }
        let gap = last.at.timeIntervalSince(first.at) / Double(last.word - first.word)
        return (0.12...2.5).contains(gap) ? gap : nil
    }

    /// When the next slide's line should begin.
    func ends(_ count: Int) -> Date? {
        guard let start, count > 0 else { return nil }
        if let length { return start.addingTimeInterval(length) }
        // Only this line is known. Singers take a breath before the next one.
        return gap(count).map { start.addingTimeInterval($0 * (Double(count) + 1.5)) }
    }

    /// When the slide's own line began, so words sung before it aren't taken for it.
    var began: Date? { start }

    /// Learns how long a line takes from the slides whose words were heard.
    private mutating func settle() {
        guard let entry, let start, !heard.isEmpty else { return }
        if let last, entry > last.entry, entry - last.entry <= 4 {
            let each = start.timeIntervalSince(last.at) / Double(entry - last.entry)
            // A break in the singing isn't the length of a line.
            if (1.5...30).contains(each), length.map({ each > $0 * 0.6 && each < $0 * 1.6 }) ?? true { lengths = Array((lengths + [each]).suffix(5)) }
        }
        last = Start(entry: entry, at: start)
    }
}
