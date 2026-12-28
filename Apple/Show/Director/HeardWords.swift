import Foundation

/// Words as they are compared: lowercase, without punctuation, with short forms opened up.
enum HeardWords {
    private static let forms: [String: String] = [
        "gonna": "going to", "wanna": "want to", "gotta": "got to", "cause": "because", "til": "until", "till": "until", "ya": "you",
        "im": "i am", "ive": "i have", "ill": "i will", "id": "i would", "youre": "you are", "youve": "you have", "theres": "there is",
        "its": "it is", "dont": "do not", "cant": "can not", "cannot": "can not", "wont": "will not", "lets": "let us", "thats": "that is",
        "heres": "here is", "whats": "what is", "hes": "he is", "shes": "she is", "were": "were", "theyre": "they are", "aint": "is not",
        "oclock": "o'clock", "alright": "all right", "okay": "ok"
    ]
    /// Words too common to place a voice by themselves.
    static let common: Set<String> = [
        "the", "a", "an", "and", "of", "to", "in", "is", "it", "that", "i", "you", "he", "she", "we", "they", "my", "your", "his", "her", "our", "their", "me", "him",
        "us", "them", "for", "on", "with", "as", "be", "are", "was", "were", "am", "at", "by", "from", "this", "but", "or", "not", "will", "shall", "have", "has",
        "had", "do", "so", "all", "oh", "yeah", "unto", "there", "which", "who", "when", "then", "than", "if", "up", "out", "no", "let", "can", "would"
    ]

    /// Every word, keeping digits. "John 3:16" becomes john, 3, 16.
    static func split(_ text: String) -> [String] {
        let plain = text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
        return plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The words a voice is matched against, with short forms opened up so "I'm" and "I am" are the same.
    static func normalized(_ text: String) -> [String] { normalized(split(text)) }

    static func normalized(_ words: [String]) -> [String] {
        words.flatMap { word -> [String] in
            let plain = word.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !plain.isEmpty else { return [] }
            return forms[plain]?.split(separator: " ").map(String.init) ?? [plain]
        }
    }

    /// How alike two words are, from 0 to 1. Endings (love, loved, loving) and small slips of hearing count as close.
    static func likeness(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let short = min(a.count, b.count), long = max(a.count, b.count)
        guard short >= 3, long - short <= 4 else { return 0 }
        if stem(a) == stem(b) { return 0.92 }
        guard short >= 4 else { return 0 }
        let likeness = 1 - Double(distance(Array(a.utf8), Array(b.utf8))) / Double(long)
        return likeness >= 0.72 ? likeness * 0.95 : 0
    }

    static func stem(_ word: String) -> String {
        for ending in ["ings", "ing", "eth", "est", "ed", "es", "s", "d", "e"] where word.count - ending.count >= 3 && word.hasSuffix(ending) {
            return String(word.dropLast(ending.count))
        }
        return word
    }

    /// The number of letters to change to turn one word into the other.
    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var last = row[0]
            row[0] = i + 1
            for j in b.indices {
                let above = row[j + 1]
                row[j + 1] = a[i] == b[j] ? last : 1 + min(last, above, row[j])
                last = above
            }
        }
        return row[b.count]
    }
}

/// The words heard lately with when they were heard. A listening engine corrects its last words as it hears more, so
/// each update replaces the end. Kept in memory only.
struct HeardTranscript {
    struct Word: Equatable { let text: String; let at: Date }
    private(set) var words: [Word] = []
    /// How many words have been heard in all, including ones since forgotten.
    private(set) var total = 0

    /// Takes the engine's latest words. `count` is how many it has given in all, `tail` the last of them.
    /// `ages` is how many seconds ago each word was said, where the engine knows, and otherwise they count as said now.
    mutating func update(tail: [String], count: Int, at now: Date, keeping seconds: Double = 60, ages: [Double]? = nil) {
        let start = count - tail.count
        // Words that didn't change keep the time they were first heard.
        let first = total - words.count
        var next = start > first ? Array(words.prefix(max(0, start - first))) : []
        for (offset, text) in tail.enumerated() {
            let index = start + offset - first
            if words.indices.contains(index), words[index].text == text { next.append(words[index]) }
            else if let ages, ages.indices.contains(offset) { next.append(Word(text: text, at: now.addingTimeInterval(-ages[offset]))) }
            else { next.append(Word(text: text, at: words.indices.contains(index) ? words[index].at : now)) }
        }
        words = next.filter { now.timeIntervalSince($0.at) <= seconds }
        total = count
    }

    mutating func clear() { words = []; total = 0 }
    func last(_ count: Int) -> [String] { words.suffix(count).map(\.text) }
}
