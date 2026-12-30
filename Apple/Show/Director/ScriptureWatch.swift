import Foundation

/// The one place that decides whether a Bible passage that was heard is wanted on the screens or is only being quoted
/// (Jerry, December 2026). People who read from the Bible say where they are reading and send everyone there. A leader who
/// shouts a psalm while people praise, or a preacher who says "the Bible says we are a chosen nation", is quoting, and the
/// service stays where it is.
struct ScriptureWatch {
    /// When the people were last told to get their Bibles, or that the preaching begins.
    private var calledAt: Date?
    /// The passage named last, for "put it on the screens" said after it.
    private var last: (reference: SpokenReference, at: Date)?

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }
    /// Sends people to a passage, whatever part of the service it is.
    private static let sending = phrases([
        "turn with me", "turn to", "turn in", "turn your", "turn over to", "lets turn", "flip to", "flip over to", "go with me", "go over to", "meet me in", "meet me at", "join me in", "look with me",
        "open your bible", "open your bibles", "open up your bible", "open up your bibles", "open to", "grab your bible", "grab your bibles", "get your bible", "get your bibles", "take your bible", "take your bibles",
        "if you have your bible", "if you have your bibles", "stand for the reading", "for the reading of", "reading of the word", "reading of gods word", "scripture reading", "scripture lesson", "be reading", "reading from", "reading comes from", "reading is",
        "reading this morning", "reading tonight", "reading today", "read from", "read with me", "lets read", "let us read", "read my scripture", "read the scripture", "our scripture", "our text", "our reading", "my text", "text is", "text comes from", "passage is",
        "scripture comes from", "scripture is", "tonights scripture", "todays scripture", "this mornings scripture", "put up", "pull up", "bring up", "lets look at", "let us look at"
    ])
    /// Said right after a passage by someone about to read it with everyone.
    private static let reading = phrases(["lets read", "let us read", "read with me", "read it with me", "read together", "when you have it say amen", "when you get there say amen", "if you are there", "and i am reading", "and im reading"])
    /// Says that the time for the Bible has come, before any passage is named.
    private static let calling = phrases([
        "ready for the word", "time for the word", "preaching time", "time to preach", "want to preach", "going to preach", "here to preach", "my subject", "my text", "my sermon", "reading of the word", "reading of gods word", "reading of our scripture", "scripture reading",
        "hear the word of the lord", "open your bible", "open your bibles", "open up your bible", "open up your bibles", "grab your bible", "grab your bibles", "get your bible", "get your bibles", "take your bible", "take your bibles", "if you have your bible", "if you have your bibles"
    ])

    private static func has(_ list: [[String]], in words: [String]) -> Bool {
        list.contains { phrase in words.count >= phrase.count && (0...words.count - phrase.count).contains { Array(words[$0..<$0 + phrase.count]) == phrase } }
    }

    static func sends(_ words: [String]) -> Bool { has(sending, in: words) || command(in: words) != nil }
    static func isAboutToBeRead(_ after: [String]) -> Bool { has(reading, in: after) || command(in: after) != nil }

    /// Where "put it on the screens", "pull that scripture up" or the like is. It is said to whoever runs the screens, about
    /// what was just named or quoted, so "put the giving number on the screens" isn't one. The passage can
    /// be named in the middle of it.
    static func command(in words: [String], naming passages: [Range<Int>] = []) -> Range<Int>? {
        let verbs: Set = ["put", "pull", "throw", "show", "bring"], asked: Set = ["get", "have"], scripture: Set = ["scripture", "scriptures", "verse", "verses", "passage"]
        let what = scripture.union(["it", "that", "this", "those", "these", "them", "one", "the", "my", "our", "up", "back", "on", "to", "all", "for", "me", "us", "please"])
        for index in words.indices.reversed() where ["screen", "screens", "up"].contains(words[index]) {
            let near = max(0, index - 10)..<index
            guard let verb = near.last(where: { at in
                verbs.contains(words[at]) || asked.contains(words[at]) && words[max(0, at - 2)..<at].contains { ["can", "could", "may", "lets"].contains($0) }
            }) else { continue }
            let between = ((verb + 1)..<index).filter { at in !passages.contains { $0.contains(at) } }.map { words[$0] }
            guard between.allSatisfy(what.contains), words[index] == "up" ? between.contains(where: scripture.contains) : between.contains(where: ["on", "to"].contains) else { continue }
            return verb..<index + 1
        }
        return nil
    }

    /// Takes the words that are new.
    mutating func hear(_ fresh: [String], at now: Date) { if Self.has(Self.calling, in: fresh) { calledAt = now } }
    mutating func named(_ reference: SpokenReference, at now: Date) { last = (reference, now) }
    /// Singing again, so the time for the Bible is over until someone calls for it.
    mutating func movedToSong() { calledAt = nil }

    /// Reading or preaching, where naming a book and chapter is enough. After "grab your Bibles" people often praise for a
    /// few minutes before the passage is named.
    func isTime(_ live: DirectorSituation.Live, at now: Date) -> Bool {
        live == .sermon || live == .reading || calledAt.map { now.timeIntervalSince($0) < 300 } ?? false
    }

    /// The passage "it" means in "put it on the screens".
    func meant(at now: Date) -> SpokenReference? { last.flatMap { now.timeIntervalSince($0.at) < 60 ? $0.reference : nil } }
}
