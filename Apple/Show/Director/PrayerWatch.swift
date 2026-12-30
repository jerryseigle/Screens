import Foundation

/// Knows whether someone is praying, from how they talk and not from which slide is up. This is the only place that
/// decides it: everything that could move the service asks `isPraying`, so no part of Director can think a prayer is
/// over while another thinks it goes on.
struct PrayerWatch: Equatable {
    /// The slide that is up is for a prayer, so a prayer is taken to be going on until its amen.
    private var isPrayerUp = false
    /// Someone was heard to pray while something else was up, such as in the middle of a sermon.
    private var isHeard = false
    /// The amen of this prayer was heard. What follows it may take a minute to start.
    private(set) var hasEnded = false
    /// What the AI has read as something other than prayer since it last read any as prayer: how many times, and how many
    /// words that was.
    private var readings = 0, quiet = 0

    var isPraying: Bool { (isPrayerUp || isHeard) && !hasEnded }
    /// A prayer's own slide is up and the prayer goes on.
    var isOnPrayer: Bool { isPrayerUp && !hasEnded }

    /// Another slide is up.
    mutating func moved(toPrayer: Bool) { self = PrayerWatch(); isPrayerUp = toPrayer }

    /// Takes the words heard since the slide went up, the last 40 at most.
    mutating func hear(_ words: [String], toPrayer: Bool) {
        isPrayerUp = toPrayer
        let after = Self.after(words)
        // An amen in the middle of a prayer ends nothing when they go right on praying.
        let recent = Array((after ?? words).suffix(30)), signs = Self.signs(in: recent)
        if after != nil { hasEnded = signs < 2 } else if hasEnded, signs >= 2 { hasEnded = false }
        if hasEnded { isHeard = false } else if signs >= 3 { isHeard = true } else if signs == 0, recent.count >= 25 { isHeard = false }
    }

    /// What the AI made of the last words. An amen is easily missed, and a prayer that never ended would keep the service
    /// where it is for good. It takes a good few sentences with nothing said to God, or once when a part was plainly
    /// announced. A few words out of the middle of a prayer, such as "we are here to give", tell nobody what they are, so
    /// words are counted here and not only readings.
    mutating func read(isPraying praying: Bool, _ words: [String], isAnnounced: Bool = false) {
        guard isPraying, !praying, words.count >= 4, Self.signs(in: words) == 0 else { readings = 0; quiet = 0; return }
        readings += 1
        quiet += words.count
        if readings >= 2 && quiet >= 25 || isAnnounced { hasEnded = true; isHeard = false; readings = 0; quiet = 0 }
    }

    /// Whether the people are told to pray, as in "bow your heads", which is said to them and not to God.
    static func isCalled(in words: [String]) -> Bool { calls.contains { has($0, in: words) } }

    /// Nothing said to God lately, so whoever was praying may be done.
    static func isQuiet(_ words: [String]) -> Bool { words.count >= 12 && signs(in: words) == 0 }

    // MARK: Words

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }
    private static let calls = phrases(["let us pray", "bow your heads", "bow our heads", "let us go to god", "go to the lord in prayer", "pray with me", "word of prayer", "let us go before the lord"])
    /// The longest first, so "bless your name" isn't also counted as "your name".
    private static let toGod = phrases([
        "father", "lord god", "dear lord", "dear god", "god we", "lord we", "oh god", "o god", "god today", "god this morning", "lord today", "we thank you", "thank you for", "i thank you", "we give you", "give your name", "we bless your", "bless your name",
        "your name", "we ask", "we pray", "we come", "before you", "you are the", "you are our", "in the name of", "have your way", "we need you", "we praise you", "we honor you", "we ask you", "touch them", "cover them", "protect", "heal"
    ]).sorted { $0.joined().count > $1.joined().count }
    /// "His father" is someone in a story.
    private static let someones: Set<String> = ["his", "her", "my", "your", "their", "the", "a", "whose"]

    static func has(_ phrase: [String], in words: [String]) -> Bool {
        words.count >= phrase.count && (0...words.count - phrase.count).contains { Array(words[$0..<$0 + phrase.count]) == phrase }
    }

    /// How many different signs that someone is talking to God are in the words. No word counts twice. Three is a prayer.
    static func signs(in words: [String]) -> Int {
        if calls.contains(where: { has($0, in: words) }) { return 4 }
        var left = words, signs = 0
        for index in left.indices.dropFirst() where left[index] == "father" && someones.contains(left[index - 1]) { left[index] = "" }
        for phrase in toGod where left.count >= phrase.count {
            guard let start = (0...left.count - phrase.count).first(where: { Array(left[$0..<$0 + phrase.count]) == phrase }) else { continue }
            left.replaceSubrange(start..<start + phrase.count, with: [""])
            signs += 1
        }
        return signs
    }

    /// The words after a prayer's amen, or nil while it goes on. An amen by itself is only someone agreeing.
    static func after(_ words: [String]) -> [String]? {
        guard let amen = words.lastIndex(of: "amen") else { return nil }
        let before = Array(words[max(0, amen - 16)..<amen])
        guard before.contains("name") || before.contains("pray") || before.last == "amen" else { return nil }
        return Array(words[(amen + 1)...])
    }
}
