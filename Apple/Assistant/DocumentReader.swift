import Foundation
import PDFKit
#if os(macOS)
import AppKit
#endif

/// Reads sermon notes, scripts and outlines so they can become slides: Pages, Word, RTF, OpenDocument, PDF,
/// plain text and Markdown files, and Google Docs, Slides and Sheets shared by link.
@MainActor
enum DocumentReader {
    static func register(in store: StudioStore) {
        let source = CommandField("source", "string", "Full path of the file, or a docs.google.com link shared as anyone with the link.")
        store.registerNativeAsyncTool(name: "read_document", description: "Read the words of a document: Pages, Word (.docx, .doc), RTF, OpenDocument, PDF, text, Markdown, or a Google Doc, Slides or Sheet shared by link. Use it to turn sermon notes into slides.",
                                      inputs: CommandField.structure([source, CommandField("max_characters", "integer", "Longest text to return. Defaults to 60,000.", required: false, min: 100, max: 500_000)]),
                                      outputSchema: CommandField.structure([CommandField("title", "string", "Document name."), CommandField("text", "string", "Its words."),
                                                                            CommandField("characters", "integer", "Length of the whole text."), CommandField("truncated", "boolean", "The text was cut to max_characters.")]),
                                      readOnly: true) { args in
            let (title, text) = try await read(args["source"] as? String ?? "")
            let limit = (args["max_characters"] as? NSNumber)?.intValue ?? 60_000
            return ["title": title, "text": String(text.prefix(limit)), "characters": text.count, "truncated": text.count > limit]
        }
        store.registerNativeAsyncTool(name: "import_document_as_slides", description: "Make a presentation from a document, such as sermon notes: one slide per paragraph, per heading section, or per line. Long paragraphs are split so slides stay readable.",
                                      inputs: CommandField.structure([source, CommandField("title", "string", "Presentation name. Defaults to the document's name.", required: false),
                                                                      CommandField("split", "string", "paragraphs (default), headings or lines.", required: false, choices: ["paragraphs", "headings", "lines"]),
                                                                      CommandField("max_words", "integer", "Longest slide in words. Defaults to 40.", required: false, min: 5, max: 200)]),
                                      outputSchema: CommandField.structure([CommandField("item_id", "string", "New presentation."), CommandField("slides", "integer", "Slides made.")])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let (title, text) = try await read(args["source"] as? String ?? "")
            let chunks = split(text, mode: args["split"] as? String ?? "paragraphs", maxWords: (args["max_words"] as? NSNumber)?.intValue ?? 40)
            guard !chunks.isEmpty else { throw StudioError("The document has no words to put on slides.") }
            var presentation = ImportedPresentation(title: args["title"] as? String ?? title, kind: .message, source: "Document")
            presentation.slides = chunks.map { .init(label: String($0.prefix(28)).components(separatedBy: "\n")[0], text: $0) }
            let result = try ImportCommands.add(presentation, to: "service", section: nil, store: store)
            return ["item_id": result["item_id"] ?? "", "slides": chunks.count]
        }
    }

    static func read(_ source: String) async throws -> (title: String, text: String) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http"), let url = URL(string: trimmed) { return try await google(url) }
        let url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("That document is not on this Mac.") }
        let title = url.deletingPathExtension().lastPathComponent
        let text: String
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let document = PDFDocument(url: url) else { throw StudioError("That PDF could not be opened.") }
            text = document.string ?? ""
        case "pages":
            let folder = try FileFormats.unpack(url)
            let data = try FileFormats.iwa(folder.appendingPathComponent("Index/Document.iwa"))
            text = FileFormats.iworkText(data).filter { $0.kind == 0 || $0.kind == 3 }.map(\.text).joined(separator: "\n\n")
        case "gdoc", "gslides", "gsheet":
            let record = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSONRecord ?? [:]
            if let link = record["url"] as? String, let web = URL(string: link) { return try await google(web) }
            if let id = record["doc_id"] as? String {
                let kind = ["gdoc": "document", "gslides": "presentation", "gsheet": "spreadsheets"][url.pathExtension.lowercased()]!
                return try await google(URL(string: "https://docs.google.com/\(kind)/d/\(id)/edit")!)
            }
            throw StudioError("That Google Drive shortcut has no link.")
        case "txt", "md", "markdown", "text":
            text = try String(contentsOf: url, encoding: .utf8)
        default:
            #if os(macOS)
            let types: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "rtfd": .rtfd, "odt": .openDocument, "html": .html, "htm": .html, "webarchive": .webArchive]
            guard let type = types[url.pathExtension.lowercased()] else { throw StudioError("Screens cannot read .\(url.pathExtension) files. Save it as PDF, Word or text.") }
            text = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil).string
            #else
            // iPadOS reads RTF and web pages itself. Word and OpenDocument files are zip files of XML, read here.
            switch url.pathExtension.lowercased() {
            case "rtf": text = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
            case "rtfd": text = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil).string
            case "html", "htm": text = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.html], documentAttributes: nil).string
            case "docx": text = try Self.wordsInXML(url, part: "word/document.xml", paragraph: "</w:p>")
            case "odt": text = try Self.wordsInXML(url, part: "content.xml", paragraph: "</text:p>")
            default: throw StudioError("Screens cannot read .\(url.pathExtension) files. Save it as PDF, Word or text.")
            }
            #endif
        }
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw StudioError("No words were found in \(url.lastPathComponent).") }
        return (title, clean)
    }

    #if os(iOS)
    /// The words of a Word or OpenDocument file: its XML part with each paragraph on a line and the markup taken out.
    private static func wordsInXML(_ url: URL, part: String, paragraph: String) throws -> String {
        let folder = try FileFormats.unpack(url)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let xml = try? String(contentsOf: folder.appendingPathComponent(part), encoding: .utf8) else {
            throw StudioError("\(url.lastPathComponent) could not be read. Save it as PDF or text.")
        }
        let lines = xml.replacingOccurrences(of: paragraph, with: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return lines.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }
    #endif

    /// A Google file shared as anyone with the link, through Google's own export address.
    private static func google(_ url: URL) async throws -> (String, String) {
        guard url.host?.hasSuffix("docs.google.com") == true else {
            let (data, _) = try await URLSession.shared.data(from: url)
            return (url.lastPathComponent, String(decoding: data, as: UTF8.self))
        }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "d"), parts.indices.contains(index + 1) else { throw StudioError("That is not a Google Docs, Slides or Sheets link.") }
        let id = parts[index + 1]
        let export: String
        switch parts.dropFirst().first {
        case "presentation": export = "https://docs.google.com/presentation/d/\(id)/export/txt"
        case "spreadsheets": export = "https://docs.google.com/spreadsheets/d/\(id)/export?format=csv"
        default: export = "https://docs.google.com/document/d/\(id)/export?format=txt"
        }
        let (data, response) = try await URLSession.shared.data(from: URL(string: export)!)
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard (response as? HTTPURLResponse)?.statusCode == 200, !type.contains("text/html") else {
            throw StudioError("Google did not share that file. Set its sharing to anyone with the link, or download it and give the file instead.")
        }
        return ("Google document", String(decoding: data, as: UTF8.self))
    }

    /// Slides of readable length: by paragraph, heading section or line, with long ones split at sentence ends.
    static func split(_ text: String, mode: String, maxWords: Int) -> [String] {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var blocks: [String] = []
        switch mode {
        case "lines": blocks = lines.filter { !$0.isEmpty }
        case "headings":
            var current: [String] = []
            for line in lines where !line.isEmpty {
                let heading = line.hasPrefix("#") || (line.count < 60 && !line.hasSuffix(".") && line == line.capitalized && current.count > 0)
                if heading, !current.isEmpty { blocks.append(current.joined(separator: "\n")); current = [] }
                current.append(line.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))
            }
            if !current.isEmpty { blocks.append(current.joined(separator: "\n")) }
        default:
            blocks = text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return blocks.flatMap { block -> [String] in
            let words = block.split(whereSeparator: \.isWhitespace)
            guard words.count > maxWords else { return [block] }
            var pieces: [String] = [], current = ""
            block.enumerateSubstrings(in: block.startIndex..., options: .bySentences) { sentence, _, _, _ in
                guard let sentence else { return }
                if !current.isEmpty, (current + sentence).split(whereSeparator: \.isWhitespace).count > maxWords { pieces.append(current.trimmingCharacters(in: .whitespaces)); current = "" }
                current += sentence
            }
            if !current.isEmpty { pieces.append(current.trimmingCharacters(in: .whitespaces)) }
            return pieces
        }
    }
}
