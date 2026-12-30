import Foundation

/// A Bible reference said out loud, such as "Genesis chapter four verse four", as it is found in the words heard.
struct SpokenReference: Equatable {
    /// A book of the Bible with how many verses each chapter has, from the Bible in use.
    struct Book: Equatable {
        let name: String
        let code: String
        let verses: [Int]
    }

    let book: Book
    let chapter: Int
    var verse: Int?
    var endVerse: Int?
    /// Where it is in the words, so what was said before and after can be weighed.
    let words: Range<Int>
    /// "through" or "to" was said, so more is coming and a range must not be cut short.
    var isOpen = false

    var text: String {
        let name = book.code == "PSA" ? "Psalm" : book.name
        guard let verse else { return "\(name) \(chapter)" }
        return "\(name) \(chapter):\(verse)" + (endVerse.map { "–\($0)" } ?? "")
    }

    /// The passage alone, to tell whether it was already dealt with.
    var key: String { "\(book.code) \(chapter):\(verse ?? 0)" }

    // MARK: Hearing one

    /// Every reference in the words, first to last.
    static func all(in words: [String], books: [Book]) -> [SpokenReference] {
        var found: [SpokenReference] = [], index = 0
        while index < words.count {
            if let (book, after) = book(in: words, at: index, books: books), let reference = numbers(words, after, book, start: index) {
                found.append(reference)
                index = reference.words.upperBound
            } else { index += 1 }
        }
        return found
    }

    /// Books named without a chapter, which is enough to get one ready but not to show it.
    static func booksNamed(in words: [String], books: [Book]) -> [Book] {
        words.indices.compactMap { book(in: words, at: $0, books: books)?.0 }
    }

    /// Whether any word is a book's name, or the end of one, as in "Peter one".
    static func mentionsBook(_ words: [String], books: [Book]) -> Bool { words.contains(where: isBookWord) || !booksNamed(in: words, books: books).isEmpty }

    /// "Verse five", "verses five through eight" or "chapter two" while a passage is open.
    static func within(_ words: [String], book: Book, chapter: Int) -> SpokenReference? {
        for index in words.indices.reversed() {
            if ["verse", "verses"].contains(words[index]), let (verse, after) = number(words, index + 1), book.verses.indices.contains(chapter - 1), verse <= book.verses[chapter - 1], verse > 0 {
                let range = range(words, after, from: verse, limit: book.verses[chapter - 1])
                return SpokenReference(book: book, chapter: chapter, verse: verse, endVerse: range.end, words: index..<range.after, isOpen: range.open)
            }
            if words[index] == "chapter", !(index > 0 && isBookWord(words[index - 1])), let (next, after) = number(words, index + 1), book.verses.indices.contains(next - 1) {
                return numbers(words, index + 1, book, start: index) ?? SpokenReference(book: book, chapter: next, words: index..<after)
            }
        }
        return nil
    }

    private static func isBookWord(_ word: String) -> Bool { spoken.values.contains { $0.contains { $0.last == word } } }

    /// How the books are said, by code, as words.
    private static let spoken: [String: [[String]]] = {
        var names: [String: [String]] = [
            "GEN": ["genesis"], "EXO": ["exodus"], "LEV": ["leviticus"], "NUM": ["numbers"], "DEU": ["deuteronomy"], "JOS": ["joshua"], "JDG": ["judges"], "RUT": ["ruth"],
            "EZR": ["ezra"], "NEH": ["nehemiah"], "EST": ["esther"], "JOB": ["job"], "PSA": ["psalm", "psalms", "the psalm"], "PRO": ["proverbs", "proverb"],
            "ECC": ["ecclesiastes"], "SNG": ["song of solomon", "song of songs", "songs of solomon"], "ISA": ["isaiah"], "JER": ["jeremiah"], "LAM": ["lamentations"], "EZK": ["ezekiel"],
            "DAN": ["daniel"], "HOS": ["hosea"], "JOL": ["joel"], "AMO": ["amos"], "OBA": ["obadiah"], "JON": ["jonah"], "MIC": ["micah"], "NAM": ["nahum"], "HAB": ["habakkuk"],
            "ZEP": ["zephaniah"], "HAG": ["haggai"], "ZEC": ["zechariah"], "MAL": ["malachi"], "MAT": ["matthew"], "MRK": ["mark"], "LUK": ["luke"], "JHN": ["john"],
            "ACT": ["acts"], "ROM": ["romans"], "GAL": ["galatians"], "EPH": ["ephesians"], "PHP": ["philippians"], "COL": ["colossians"], "TIT": ["titus"], "PHM": ["philemon"],
            "HEB": ["hebrews"], "JAS": ["james"], "JUD": ["jude"], "REV": ["revelation", "revelations"]
        ]
        let pairs = [("SA", "samuel", 2), ("KI", "kings", 2), ("CH", "chronicles", 2), ("CO", "corinthians", 2), ("TH", "thessalonians", 2), ("TI", "timothy", 2), ("PE", "peter", 2), ("JN", "john", 3)]
        let counts = [1: ["first", "1", "1st", "one"], 2: ["second", "2", "2nd", "two"], 3: ["third", "3", "3rd", "three"]]
        for (code, name, books) in pairs { for number in 1...books { names["\(number)\(code)"] = counts[number]!.map { $0 + " " + name } } }
        return names.mapValues { $0.map { $0.split(separator: " ").map(String.init) } }
    }()

    private static func book(in words: [String], at index: Int, books: [Book]) -> (Book, Int)? {
        var best: (Book, Int)?
        for book in books {
            for name in spoken[book.code] ?? [HeardWords.split(book.name)] where words.count - index >= name.count && name.count > (best.map { $0.1 - index } ?? 0) {
                let said = words[index..<index + name.count]
                // Long names forgive a slip of hearing, such as Philipians. Short ones are also people's names and must be exact.
                if zip(said, name).allSatisfy({ $0 == $1 || ($1.count >= 7 && HeardWords.likeness($0, $1) >= 0.78) }) { best = (book, index + name.count) }
            }
        }
        return best
    }

    /// The chapter and verses after a book's name.
    private static func numbers(_ words: [String], _ from: Int, _ book: Book, start: Int) -> SpokenReference? {
        var index = from
        while words.indices.contains(index), ["chapter", "chapters", "number", "the"].contains(words[index]) { index += 1 }
        guard let first = number(words, index) else { return nil }
        var chapter = first.value, verse: Int?
        index = first.after
        // John 316 is John 3:16, and Jude 5 is verse 5 of its one chapter.
        if !book.verses.indices.contains(chapter - 1) {
            let digits = String(chapter)
            let split = (1..<max(2, digits.count)).lazy.compactMap { cut -> (Int, Int)? in
                guard let c = Int(digits.prefix(cut)), let v = Int(digits.dropFirst(cut)), book.verses.indices.contains(c - 1), (1...book.verses[c - 1]).contains(v) else { return nil }
                return (c, v)
            }.first
            if let split { (chapter, verse) = (split.0, split.1) }
            else if book.verses.count == 1, (1...book.verses[0]).contains(chapter) { verse = chapter; chapter = 1 }
            else { return nil }
        }
        guard book.verses.indices.contains(chapter - 1) else { return nil }
        let limit = book.verses[chapter - 1]
        var next = index
        while words.indices.contains(next), ["and", "verse", "verses", "beginning", "starting", "at", "with", "in", "the", "from"].contains(words[next]) { next += 1 }
        let saidVerse = next > index && words[index..<next].contains { $0.hasPrefix("verse") }
        // "First Peter two and nine" is how many preachers say 2:9. "Acts two and three thousand souls" is not a verse.
        let saidAnd = next == index + 1 && words[index] == "and"
        if verse == nil, next == index || saidVerse || saidAnd, let (value, after) = number(words, next), (1...limit).contains(value),
           !saidAnd || !words.indices.contains(after) || !["men", "women", "people", "souls", "hundred", "thousand", "others", "more"].contains(words[after]) { verse = value; index = after }
        guard let verse else { return SpokenReference(book: book, chapter: chapter, words: start..<index, isOpen: saidVerse) }
        let range = range(words, index, from: verse, limit: limit)
        return SpokenReference(book: book, chapter: chapter, verse: verse, endVerse: range.end, words: start..<range.after, isOpen: range.open)
    }

    private static func range(_ words: [String], _ index: Int, from verse: Int, limit: Int) -> (end: Int?, after: Int, open: Bool) {
        guard words.indices.contains(index), ["through", "to", "thru", "till", "until", "and"].contains(words[index]) else { return (nil, index, false) }
        var next = index + 1
        while words.indices.contains(next), ["verse", "verses"].contains(words[next]) { next += 1 }
        if let (end, after) = number(words, next), end > verse, end <= limit { return (end, after, false) }
        return (nil, index, words[index] != "and" && next >= words.count)
    }

    // MARK: Numbers

    private static let units = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9]
    private static let teens = ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
    private static let ordinals = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10]

    /// A number as it is said: 23, "twenty three", "one hundred and nineteen" or "one nineteen".
    static func number(_ words: [String], _ index: Int) -> (value: Int, after: Int)? {
        guard words.indices.contains(index) else { return nil }
        let word = words[index]
        if let value = Int(word) { return value > 0 && value < 200_000 ? (value, index + 1) : nil }
        func small(_ at: Int) -> (value: Int, after: Int)? {
            guard words.indices.contains(at) else { return nil }
            if let ten = tens[words[at]] {
                if words.indices.contains(at + 1), let unit = units[words[at + 1]] { return (ten + unit, at + 2) }
                return (ten, at + 1)
            }
            return (teens[words[at]] ?? units[words[at]]).map { ($0, at + 1) }
        }
        if units[word] == 1 || word == "a", words.indices.contains(index + 1) {
            if words[index + 1] == "hundred" {
                let more = words.indices.contains(index + 2) && words[index + 2] == "and" ? index + 3 : index + 2
                return small(more).map { (100 + $0.value, $0.after) } ?? (100, index + 2)
            }
            // "One nineteen" is 119, as people say Psalm 119.
            if word == "one", tens[words[index + 1]] != nil || teens[words[index + 1]] != nil, let rest = small(index + 1) { return (100 + rest.value, rest.after) }
        }
        return small(index) ?? ordinals[word].map { ($0, index + 1) }
    }
}
