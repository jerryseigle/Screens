import Foundation
import SQLite3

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

/// The open Bibles. Each is opened from its encrypted file into memory when it is first used.
@MainActor
enum Bibles {
    private static var open: [String: ScriptureText] = [:]
    /// Bibles the checks open from a file in our format, as a download would be, since they have no Screens Cloud.
    private(set) static var forChecks: [String: BibleTranslation] = [:]

    static func text(_ translation: BibleTranslation) throws -> ScriptureText {
        if let text = open[translation.id] { return text }
        let text = try ScriptureText(file: BibleLibrary.shared.openDownload(translation.id))
        open[translation.id] = text
        return text
    }

    /// Opens a Bible file for the checks.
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
    private let db: OpaquePointer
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
    private enum Value { case text(String), integer(Int) }

    /// Holds a downloaded Bible in memory only. The words are never written to disk unencrypted.
    convenience init(file: BibleFileContents) throws {
        try self.init(memoryBooks: file.books.map { ($0.code, $0.name) })
        try fill(file.books.enumerated().flatMap { index, book in
            book.chapters.enumerated().flatMap { chapter, verses in verses.enumerated().map { (index + 1, chapter + 1, $0.offset + 1, $0.element) } }
        })
        try readVerseCounts()
    }

    private init(memoryBooks: [(code: String, name: String)]) throws {
        var opened: OpaquePointer?
        guard sqlite3_open_v2(":memory:", &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let opened else {
            sqlite3_close(opened)
            throw StudioError("There isn't enough memory to open this Bible.")
        }
        db = opened
        guard sqlite3_exec(db, "CREATE TABLE book (id INTEGER PRIMARY KEY, name TEXT, code TEXT); CREATE TABLE verse (book_id INTEGER, chapter INTEGER, number INTEGER, text TEXT, PRIMARY KEY (book_id, chapter, number))", nil, nil, nil) == SQLITE_OK else {
            throw StudioError("This Bible could not be opened.")
        }
        guard !memoryBooks.isEmpty else { throw StudioError("This Bible has no books.") }
        for (index, book) in memoryBooks.enumerated() {
            _ = try query("INSERT INTO book (id, name, code) VALUES (?, ?, ?)", [.integer(index + 1), .text(book.name), .text(book.code)]) { _ in () }
            books.append(Book(id: index + 1, name: book.name, code: book.code))
        }
    }

    private func readVerseCounts() throws {
        let counts = try query("SELECT book_id, chapter, MAX(number) FROM verse GROUP BY book_id, chapter ORDER BY book_id, chapter", []) { row in
            (Int(sqlite3_column_int(row, 0)), Int(sqlite3_column_int(row, 1)), Int(sqlite3_column_int(row, 2)))
        }
        for index in books.indices { books[index].verseCounts = [] }
        for (book, chapter, count) in counts where books.indices.contains(book - 1) {
            while books[book - 1].verseCounts.count < chapter - 1 { books[book - 1].verseCounts.append(0) }
            books[book - 1].verseCounts.append(count)
        }
    }

    /// Adds verses (book ID, chapter, verse number, words) in one transaction.
    private func fill(_ verses: [(Int, Int, Int, String)]) throws {
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        defer { sqlite3_exec(db, "COMMIT", nil, nil, nil) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO verse (book_id, chapter, number, text) VALUES (?, ?, ?, ?)", -1, &statement, nil) == SQLITE_OK, let statement else {
            throw StudioError("This Bible could not be opened.")
        }
        defer { sqlite3_finalize(statement) }
        for (book, chapter, number, text) in verses {
            sqlite3_bind_int(statement, 1, Int32(book)); sqlite3_bind_int(statement, 2, Int32(chapter)); sqlite3_bind_int(statement, 3, Int32(number))
            sqlite3_bind_text(statement, 4, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            guard sqlite3_step(statement) == SQLITE_DONE else { throw StudioError("This Bible could not be opened.") }
            sqlite3_reset(statement)
        }
    }

    deinit { sqlite3_close(db) }

    func search(_ words: String, limit: Int, offset: Int) throws -> (verses: [ScriptureVerse], more: Bool) {
        let phrase = words.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "'", with: "’")
        guard !phrase.isEmpty else { throw StudioError("Enter a word or phrase to search for.") }
        guard (1...100).contains(limit), offset >= 0 else { throw StudioError("Use a page size of 1 to 100 and a nonnegative offset.") }
        let rows = try query("""
            SELECT b.name, v.chapter, v.number, v.text FROM verse v JOIN book b ON v.book_id = b.id
            WHERE instr(lower(v.text), lower(?)) > 0
            ORDER BY v.book_id, v.chapter, v.number LIMIT ? OFFSET ?
            """, [.text(phrase), .integer(limit + 1), .integer(offset)]) { row in
                let name = Self.string(row, 0) == "Psalms" ? "Psalm" : Self.string(row, 0)
                return ScriptureVerse(reference: "\(name) \(sqlite3_column_int(row, 1)):\(sqlite3_column_int(row, 2))", text: Self.string(row, 3))
            }
        return (Array(rows.prefix(limit)), rows.count > limit)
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
        let rows = try query("""
            SELECT chapter, number, text FROM verse
            WHERE book_id = ? AND (chapter, number) >= (?, ?) AND (chapter, number) <= (?, ?)
            ORDER BY chapter, number
            """, [.integer(book.id), .integer(chapter), .integer(start ?? 1), .integer(endChapter), .integer(end ?? Int(Int32.max))]) { row in
                (Int(sqlite3_column_int(row, 0)), Int(sqlite3_column_int(row, 1)), Self.string(row, 2))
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

    private static func string(_ row: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(row, index).map { String(cString: $0) } ?? ""
    }

    private func query<T>(_ sql: String, _ values: [Value], read: (OpaquePointer) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw StudioError("The bundled Bible index could not be read.")
        }
        defer { sqlite3_finalize(statement) }
        for (position, value) in values.enumerated() {
            let index = Int32(position + 1)
            let result: Int32
            switch value {
            case .integer(let number): result = sqlite3_bind_int64(statement, index, sqlite3_int64(number))
            case .text(let text):
                result = sqlite3_bind_text(statement, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard result == SQLITE_OK else { throw StudioError("The Bible search could not be prepared.") }
        }
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(read(statement))
            case SQLITE_DONE: return rows
            default: throw StudioError("The Bible search could not be completed.")
            }
        }
    }
}
