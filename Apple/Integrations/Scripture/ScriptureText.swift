import Foundation

struct ScriptureVerse: Codable, Identifiable, Equatable {
    let reference: String
    let text: String
    var id: String { reference }
    /// The verse's own number, for verse numbers on a slide.
    var number: String { reference.split(separator: ":").last.map(String.init) ?? "" }
}

struct ScripturePassage {
    let reference: String
    let verses: [ScriptureVerse]
}

/// Where a passage starts and ends, for the Book, Chapter and Verse menus.
struct ScriptureLocation: Equatable {
    var bookID: Int
    var chapter: Int
    var verse: Int?
    var endChapter: Int
    var endVerse: Int?
}

/// A Bible Screens can show. Every one comes from Screens Cloud and is downloaded to this Mac (BibleLibrary).
struct BibleTranslation: Hashable {
    let id: String
    var name: String
    /// The credit shown beside a reference.
    var abbreviation: String
    var copyright = ""

    var rawValue: String { id }

    /// A Bible by its ID, when it is on this Mac.
    @MainActor
    init?(rawValue: String) {
        guard let found = BibleLibrary.shared.translation(rawValue) ?? Bibles.forChecks[rawValue] else { return nil }
        self = found
    }

    init(id: String, name: String, abbreviation: String, copyright: String = "") {
        self.id = id; self.name = name; self.abbreviation = abbreviation; self.copyright = copyright
    }
}

/// A downloaded Bible's words, as Screens Cloud sends them (BibleFile in the cloud service). `chapters[c][v]` is verse
/// v + 1 of chapter c + 1, and an empty verse is a number this edition leaves out.
struct BibleFileContents: Decodable {
    struct Book: Decodable { let code: String; let name: String; let chapters: [[String]] }
    let id: String
    let name: String
    let abbreviation: String
    var copyright = ""
    let books: [Book]

    enum CodingKeys: String, CodingKey { case id, name, abbreviation, copyright, books }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? id
        abbreviation = try values.decodeIfPresent(String.self, forKey: .abbreviation) ?? id.uppercased()
        copyright = try values.decodeIfPresent(String.self, forKey: .copyright) ?? ""
        books = try values.decode([Book].self, forKey: .books)
    }
}

/// The open Bibles. Each is opened from its encrypted file into memory when it is first used.
@MainActor
enum Bibles {
    private static var open: [String: ScriptureText] = [:]
    /// Bibles opened from a file in our format, as a download would be.
    private(set) static var forChecks: [String: BibleTranslation] = [:]

    static func text(_ translation: BibleTranslation) throws -> ScriptureText {
        if let text = open[translation.id] { return text }
        let text = try ScriptureText(file: BibleLibrary.shared.openDownload(translation.id))
        open[translation.id] = text
        return text
    }

    static func isOpen(_ id: String) -> Bool { open[id] != nil }

    /// Opens a Bible file for the checks, and for Screens Cloud, which brings the words itself.
    @discardableResult
    static func openForChecks(_ file: BibleFileContents) throws -> BibleTranslation {
        let translation = BibleTranslation(id: file.id, name: file.name, abbreviation: file.abbreviation, copyright: file.copyright)
        open[file.id] = try ScriptureText(file: file)
        forChecks[file.id] = translation
        return translation
    }

    /// Closes a Bible, so it is read again: after a new download, or when it is removed from this Mac.
    static func close(_ id: String) { open[id] = nil }
}

/// A Bible's words, held in memory only. They are never written to disk unencrypted.
final class ScriptureText {
    private(set) var books: [Book] = []
    struct Book: Identifiable, Equatable {
        let id: Int
        let name: String
        let code: String
        /// How many verses each chapter has, first chapter first.
        var verseCounts: [Int] = []
        /// The name in a reference: one psalm is Psalm 23, not Psalms 23.
        var referenceName: String { code == "PSA" ? "Psalm" : name }
    }
    private static let referencePattern = try! NSRegularExpression(
        // Spaces work in place of the colon and the dash, so John 3 16 18 is John 3:16–18.
        pattern: #"^(.+?)\s*(\d{1,3})(?:(?:\s*[:.]\s*|\s+)(\d{1,3})(?:(?:\s*[-–—]\s*|\s+)(?:(\d{1,3})\s*:\s*)?(\d{1,3}))?)?$"#
    )
    /// The words of each book, by chapter and verse, both from 0. An empty verse is a number this edition leaves out.
    private let words: [[[String]]]

    /// Every verse by book and chapter, for finding a verse from its words. Kept in memory only.
    var searchable: [(code: String, chapters: [[String]])] { zip(books, words).map { ($0.code, $1) } }

    /// Holds a downloaded Bible in memory only. The words are never written to disk unencrypted.
    init(file: BibleFileContents) throws {
        guard !file.books.isEmpty else { throw StudioError("This Bible has no books.") }
        words = file.books.map(\.chapters)
        books = file.books.enumerated().map { index, book in
            Book(id: index + 1, name: book.name, code: book.code, verseCounts: book.chapters.map(\.count))
        }
    }

    func search(_ words: String, limit: Int, offset: Int) throws -> (verses: [ScriptureVerse], more: Bool) {
        let phrase = words.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "'", with: "’")
        guard !phrase.isEmpty else { throw StudioError("Enter a word or phrase to search for.") }
        guard (1...100).contains(limit), offset >= 0 else { throw StudioError("Use a page size of 1 to 100 and a nonnegative offset.") }
        let wanted = phrase.utf8.map(Self.small)
        var found: [ScriptureVerse] = [], skipped = 0
        for (book, chapters) in zip(books, self.words) {
            for (chapter, verses) in chapters.enumerated() {
                for (number, text) in verses.enumerated() where Self.contains(text, wanted) {
                    if skipped < offset { skipped += 1; continue }
                    if found.count == limit { return (found, true) }
                    found.append(ScriptureVerse(reference: "\(book.referenceName) \(chapter + 1):\(number + 1)", text: text))
                }
            }
        }
        return (found, false)
    }

    /// Letters A to Z match either case.
    private static func small(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte + 32 : byte }

    private static func contains(_ text: String, _ wanted: [UInt8]) -> Bool {
        var text = text
        return text.withUTF8 { bytes in
            guard bytes.count >= wanted.count else { return false }
            return (0...bytes.count - wanted.count).contains { start in
                var index = 0
                while index < wanted.count, small(bytes[start + index]) == wanted[index] { index += 1 }
                return index == wanted.count
            }
        }
    }

    /// Where a typed reference such as John 3:16–18 is.
    func locate(_ input: String) throws -> ScriptureLocation {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = Self.referencePattern.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let name = capture(1, match, source), let chapterText = capture(2, match, source), var chapter = Int(chapterText) else {
            throw StudioError("Enter a book and chapter or verse, such as John 3:16–18.")
        }
        let book = try resolveBook(name)
        var start = capture(3, match, source).flatMap(Int.init)
        if start == nil, chapter > 1, book.verseCounts.count == 1 {
            start = chapter; chapter = 1
        }
        let endChapter = capture(4, match, source).flatMap(Int.init) ?? chapter
        let end = capture(5, match, source).flatMap(Int.init) ?? start
        return ScriptureLocation(bookID: book.id, chapter: chapter, verse: start, endChapter: endChapter, endVerse: end)
    }

    /// The whole chapter a passage starts in.
    func chapter(of location: ScriptureLocation) throws -> [ScriptureVerse] {
        try passage(ScriptureLocation(bookID: location.bookID, chapter: location.chapter, verse: nil, endChapter: location.chapter, endVerse: nil)).verses
    }

    /// The verse right after or before a passage, going on into the next chapter or book, or nil at either end of the Bible.
    func verse(beside location: ScriptureLocation, forward: Bool) -> ScriptureLocation? {
        guard var book = books.first(where: { $0.id == location.bookID }) else { return nil }
        var chapter = forward ? location.endChapter : location.chapter
        guard book.verseCounts.indices.contains(chapter - 1) else { return nil }
        var verse = forward ? (location.endVerse ?? book.verseCounts[chapter - 1]) + 1 : (location.verse ?? 1) - 1
        if forward, verse > book.verseCounts[chapter - 1] {
            chapter += 1; verse = 1
            if chapter > book.verseCounts.count {
                guard let next = books.first(where: { $0.id == book.id + 1 }) else { return nil }
                book = next; chapter = 1
            }
        } else if !forward, verse < 1 {
            chapter -= 1
            if chapter < 1 {
                guard let previous = books.first(where: { $0.id == book.id - 1 }) else { return nil }
                book = previous; chapter = previous.verseCounts.count
            }
            verse = book.verseCounts[chapter - 1]
        }
        return ScriptureLocation(bookID: book.id, chapter: chapter, verse: verse, endChapter: chapter, endVerse: verse)
    }

    func passage(_ input: String) throws -> ScripturePassage { try passage(locate(input)) }

    func passage(_ location: ScriptureLocation) throws -> ScripturePassage {
        guard let book = books.first(where: { $0.id == location.bookID }) else { throw StudioError("Choose a book of the Bible.") }
        let chapter = location.chapter, start = location.verse, endChapter = location.endChapter, end = location.endVerse
        guard chapter > 0, (start ?? 1) > 0, (end ?? 1) > 0, (chapter, start ?? 1) <= (endChapter, end ?? Int.max) else {
            throw StudioError("The passage must begin at or before its final verse.")
        }
        var rows: [(Int, Int, String)] = []
        for (index, verses) in words[book.id - 1].enumerated() where (chapter...endChapter).contains(index + 1) {
            for (number, text) in verses.enumerated() where (index + 1, number + 1) >= (chapter, start ?? 1) && (index + 1, number + 1) <= (endChapter, end ?? Int.max) {
                rows.append((index + 1, number + 1, text))
            }
        }
        guard let first = rows.first, let last = rows.last, first.0 == chapter, last.0 == endChapter,
              start == nil || first.1 == start, end == nil || last.1 == end else {
            throw StudioError("That chapter or verse does not exist in \(book.name).")
        }
        var title = "\(book.referenceName) \(chapter)"
        if let start {
            title += ":\(start)"
            if endChapter != chapter { title += "–\(endChapter):\(last.1)" }
            else if last.1 != start { title += "–\(last.1)" }
        }
        let verses = rows.map { ScriptureVerse(reference: "\(book.referenceName) \($0.0):\($0.1)", text: $0.2) }
        return ScripturePassage(reference: title, verses: verses)
    }

    private func resolveBook(_ input: String) throws -> Book {
        let key = input.filter { $0.isLetter || $0.isNumber }.lowercased()
        let aliases = ["ps": "PSA", "jn": "JHN", "mt": "MAT", "mk": "MRK", "lk": "LUK", "gn": "GEN",
                       "ex": "EXO", "songofsongs": "SNG", "sos": "SNG", "canticles": "SNG", "revelations": "REV", "phil": "PHP",
                       "judg": "JDG", "jas": "JAS", "dt": "DEU", "pss": "PSA"]
        if let exact = books.first(where: { $0.code == aliases[key] || $0.code.lowercased() == key || $0.name.replacingOccurrences(of: " ", with: "").lowercased() == key }) { return exact }
        let matches = books.filter { $0.name.replacingOccurrences(of: " ", with: "").lowercased().hasPrefix(key) }
        guard matches.count == 1, let book = matches.first else { throw StudioError("Enter the full Bible book name for “\(input.trimmingCharacters(in: .whitespaces))”.") }
        return book
    }

    private func capture(_ index: Int, _ match: NSTextCheckingResult, _ text: String) -> String? {
        Range(match.range(at: index), in: text).map { String(text[$0]) }
    }
}
