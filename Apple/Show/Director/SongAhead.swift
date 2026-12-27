import Foundation

/// Following a voice with an AI alone. The AI is asked two short things about the last words heard: which line was just
/// sung, and which words come next. From its answers this works out the slide that should be up, a little ahead of the
/// voice, and takes a wrong guess back. It holds no rules about the words heard; they only go into the questions.
struct SongAhead {
    struct Move: Equatable { let entry: Int; let reason: PlaceFinder.Move.Reason }

    /// Questions for one moment. `next` is empty while the voice is still early on the slide, which halves the wait.
    struct Questions {
        let line: String
        let lineRule: String
        let next: String?
        let nextRule: String
        let up: Int
        let heard: [String]
        let total: Int
    }

    static let lineRule = """
    You match what a singer just sang to the lines of a song. Copy the one line of the song that holds the last heard words. Copy only that line. \
    When the last words are talk, praise or prayer and not in the song, write talking.
    """
    static let nextRule = """
    You are given lyrics and the last words heard from the singer, from a machine that mishears some. Reply with the few lyric words that come right after the last heard word. Reply talking when the last heard words are not lyrics.
    Example, for the lyrics "Amazing grace how sweet the sound / That saved a wretch like me":
    ...amazing grace how -> sweet the sound
    ...sweet the sound -> that saved a wretch
    ...a wretch like me praise the lord -> talking
    """

    let entries: [PlaceFinder.Entry]
    private let lines: [[(text: String, words: [String])]]
    /// The slide it worked ahead of, which the voice may still be finishing.
    private var from: Int?
    /// The voice is on the slide's last line.
    private var isEnding = false
    /// A place the AI named once. A jump needs it twice.
    private var named: [String]?
    /// Someone chose this slide, so it stays until the voice is heard on it, or is clearly somewhere else.
    private var isHeld = false
    /// Words heard in all when this slide came up.
    private var start = 0
    private(set) var up: Int?
    /// The voice is on the slide that is up, and not finishing the one before.
    var isOnSlide: Bool { from == nil && named == nil && !isHeld }

    init(entries: [PlaceFinder.Entry]) {
        self.entries = entries
        lines = entries.map { entry in
            let written = entry.text.isEmpty ? entry.words.joined(separator: " ") : entry.text
            return written.components(separatedBy: .newlines).flatMap(Self.short).map { ($0, HeardWords.normalized($0)) }.filter { !$0.1.isEmpty }
        }
    }

    /// A long line, as in a verse of Scripture, in pieces an AI can copy quickly.
    private static func short(_ line: String) -> [String] {
        let words = line.split(separator: " ").map(String.init)
        guard words.count > 10 else { return [words.joined(separator: " ")] }
        let pieces = Int((Double(words.count) / 7).rounded(.up)), size = Int((Double(words.count) / Double(pieces)).rounded(.up))
        return stride(from: 0, to: words.count, by: size).map { words[$0..<min(words.count, $0 + size)].joined(separator: " ") }
    }

    /// Another slide is up. `ahead` is true when it went up ahead of the voice, which may still be finishing the one
    /// before. Otherwise a hand sign or a person put it there, and no guess moves it until the voice reaches it.
    mutating func moved(to entry: Int?, heard total: Int, ahead: Bool = true) {
        guard entry != up else { return }
        from = ahead ? up : nil
        isHeld = !ahead && up != nil
        up = entry
        start = total
        named = nil
        isEnding = false
    }

    /// What to ask about the last words heard.
    func questions(_ heard: [String], total: Int) -> Questions? {
        guard let up, entries.indices.contains(up), !heard.isEmpty else { return nil }
        // The whole song where it is short enough, and otherwise the part around this slide, as for a long chapter.
        var near = Array(entries.indices)
        if entries.reduce(0, { $0 + $1.words.count }) > 420 { near = near.filter { $0 >= up - 4 && $0 <= up + 9 } }
        var seen: Set<[String]> = []
        let song = near.filter { seen.insert(entries[$0].words).inserted }.flatMap { lines[$0].map(\.text) }
        let shown = [up - 1, up, up + 1].filter(entries.indices.contains).flatMap { lines[$0].map(\.text) }
        let since = total - start
        let asksNext = isEnding || since >= entries[up].words.count / 2
        return Questions(line: "Heard: \"\(heard.suffix(5).joined(separator: " "))\"\nLine:", lineRule: Self.lineRule + "\nThe song:\n" + song.joined(separator: "\n") + "\ntalking",
                         next: asksNext ? "..." + heard.suffix(7).joined(separator: " ") : nil, nextRule: Self.nextRule + "\nLyrics:\n" + shown.joined(separator: "\n"),
                         up: up, heard: heard, total: total)
    }

    /// Whether the voice was on the song, and the slide to put up, if any. `since` is how many words were likely sung
    /// while the AI was answering, so the next slide isn't late by that much.
    mutating func answered(line: String, next: String?, to questions: Questions, since: Int = 0) -> (singing: Bool, move: Move?) {
        // The answer is about a slide that has since changed.
        guard let up, up == questions.up else { return (false, nil) }
        guard let found = slide(holding: HeardWords.normalized(line)) else { named = nil; return (false, nil) }
        let isLast = found.isLast, hit = entries[found.entry].words
        if hit == entries[up].words {
            isHeld = false
            named = nil
            from = nil
            isEnding = isLast
            guard let next, let after = self.after(up), coming(HeardWords.normalized(next), after: up, next: after, heard: questions.heard, left: 2 + since)?.reaches == true else { return (true, nil) }
            return (true, Move(entry: after, reason: .nextWords))
        }
        if isHeld, questions.total - start <= 16 { return (true, nil) }
        if let from, isLast, hit == entries[from].words, questions.total - start <= 6 { return (true, nil) }
        if let after = after(up), hit == entries[after].words { return (true, Move(entry: after, reason: .nextWords)) }
        guard named == hit else { named = hit; return (true, nil) }
        if let from, hit == entries[from].words { return (true, Move(entry: from, reason: .jump)) }
        let places = entries.indices.filter { entries[$0].words == hit }
        return (true, (places.first { $0 > up } ?? places.last).map { Move(entry: $0, reason: .jump) })
    }

    /// Reads what comes next by itself, which is quicker near the end of a slide. Nil when it doesn't join what was
    /// heard, as while someone talks, and then the line has to be asked about.
    mutating func expected(_ next: String, to questions: Questions, since: Int = 0) -> (singing: Bool, move: Move?)? {
        guard let up, up == questions.up, let found = coming(HeardWords.normalized(next), after: up, next: after(up), heard: questions.heard, left: 2 + since), found.joins else { return nil }
        isHeld = false
        named = nil
        from = nil
        isEnding = true
        return (true, found.reaches ? after(up).map { Move(entry: $0, reason: .nextWords) } : nil)
    }

    private func after(_ entry: Int) -> Int? {
        entries.indices.contains(entry + 1) && entries[entry].inOrder && entries[entry + 1].inOrder ? entry + 1 : nil
    }

    /// The slide with the words the AI copied, the one that is up or comes next first, and whether they reach into its
    /// last line. It may copy a whole line, part of one or two together.
    private func slide(holding copied: [String]) -> (entry: Int, isLast: Bool)? {
        guard !copied.isEmpty, copied != ["talking"] else { return nil }
        var best: (entry: Int, isLast: Bool)?, longest = 0
        for index in [up, up.flatMap(after)].compactMap({ $0 }) + Array(entries.indices) {
            let words = entries[index].words
            for place in words.indices {
                let run = zip(words[place...], copied).prefix { $0 == $1 }.count
                // Most of what it copied, so talk with a few of the song's words in it isn't taken for singing.
                guard run > longest, run >= min(3, words.count), run * 5 >= copied.count * 3 else { continue }
                longest = run
                best = (index, place + run > words.count - (lines[index].last?.words.count ?? 0))
            }
        }
        return best
    }

    /// Where the words the AI says are coming fall: whether they run into the next slide, and whether they follow on
    /// from the very last words heard.
    private func coming(_ coming: [String], after entry: Int, next: Int?, heard: [String], left: Int) -> (reaches: Bool, joins: Bool)? {
        let here = entries[entry].words, all = here + (next.map { entries[$0].words } ?? []), lately = heard.suffix(4)
        // It often starts by repeating what it was given.
        let echo = (0...min(coming.count, heard.count)).last { Array(coming.prefix($0)) == heard.suffix($0) } ?? 0
        var best = 0.0, found: (reaches: Bool, joins: Bool)?
        for place in all.indices {
            for skipped in 0..<min(2, coming.count) {
                let run = zip(all[place...], coming[skipped...]).prefix { $0 == $1 }.count
                guard run > 0 else { continue }
                let joins = (place > 0 && lately.contains(all[place - 1])) || lately.suffix(3).contains(all[place])
                let score = Double(run) + (joins ? 1.2 : 0) - Double(skipped) * 0.3
                guard run + (joins ? 1 : 0) >= 2, score > best else { continue }
                best = score
                // The two words before it are the last two heard, or it repeated them itself.
                let follows = echo >= 2 && run >= 2 || (place > 1 && Array(all[(place - 2)..<place]) == heard.suffix(2))
                // It runs into the next slide, or says that nothing but this one's last word is left.
                let sung = place - skipped + echo, isNext = place + run > here.count && sung >= here.count - left
                found = (isNext || (place + run == here.count && sung >= here.count - left + 1 && follows), follows)
            }
        }
        return found
    }
}
