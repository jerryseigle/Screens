import Foundation
import SQLite3

struct ScriptureVerse: Codable, Identifiable {
    let reference: String
    let text: String
    var id: String { reference }
}

struct ScripturePassage {
    let reference: String
    let verses: [ScriptureVerse]
}

/// The immutable publisher text is read from the application bundle, independent of service files.
final class ScriptureText {
    static let translation = "World English Bible Protestant Edition"
    private let db: OpaquePointer
    private var books: [Book] = []
    private struct Book {
        let id: Int
        let name: String
        let code: String
    }
    private static let referencePattern = try! NSRegularExpression(
        pattern: #"^(.+?)\s*(\d{1,3})\s*(?::\s*(\d{1,3})(?:\s*[-–—]\s*(?:(\d{1,3})\s*:\s*)?(\d{1,3}))?)?$"#
    )
    private enum Value { case text(String), integer(Int) }

    init(url: URL) throws {
        var opened: OpaquePointer?
        guard sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let opened else {
            sqlite3_close(opened)
            throw StudioError("The bundled Bible could not be opened.")
        }
        db = opened
        books = try query("SELECT id, name, code FROM book ORDER BY id", []) { row in
            Book(id: Int(sqlite3_column_int(row, 0)), name: Self.string(row, 1), code: Self.string(row, 2))
        }
        guard books.count == 66 else { throw StudioError("The Bible resource is incomplete.") }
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
                ScriptureVerse(reference: "\(Self.string(row, 0)) \(sqlite3_column_int(row, 1)):\(sqlite3_column_int(row, 2))", text: Self.string(row, 3))
            }
        return (Array(rows.prefix(limit)), rows.count > limit)
    }

    func passage(_ input: String) throws -> ScripturePassage {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = Self.referencePattern.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let name = capture(1, match, source), let chapterText = capture(2, match, source), var chapter = Int(chapterText) else {
            throw StudioError("Enter a book and chapter or verse, such as John 3:16–18.")
        }
        let book = try resolveBook(name)
        var start = capture(3, match, source).flatMap(Int.init)
        if start == nil, chapter > 1, ["OBA", "PHM", "2JN", "3JN", "JUD"].contains(book.code) {
            start = chapter; chapter = 1
        }
        let endChapter = capture(4, match, source).flatMap(Int.init) ?? chapter
        let end = capture(5, match, source).flatMap(Int.init) ?? start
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
        var title = "\(book.name) \(chapter)"
        if let start {
            title += ":\(start)"
            if endChapter != chapter { title += "–\(endChapter):\(last.1)" }
            else if last.1 != start { title += "–\(last.1)" }
        }
        let verses = rows.map { ScriptureVerse(reference: "\(book.name) \($0.0):\($0.1)", text: $0.2) }
        return ScripturePassage(reference: title, verses: verses)
    }

    private func resolveBook(_ input: String) throws -> Book {
        let key = input.filter { $0.isLetter || $0.isNumber }.lowercased()
        let aliases = ["ps": "PSA", "jn": "JHN", "mt": "MAT", "mk": "MRK", "lk": "LUK", "gn": "GEN",
                       "ex": "EXO", "songofsongs": "SNG", "canticles": "SNG", "revelations": "REV"]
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
