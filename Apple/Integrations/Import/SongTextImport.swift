import Foundation

/// A presentation read from another app's file, before it becomes a Screens presentation.
struct ImportedPresentation {
    struct Slide {
        var label: String
        var text: String
        var section: Int?
        var notes: String?
        var chords: String?
        var imageData: Data?
    }
    var title: String
    var kind: ItemKind = .song
    var sections: [(name: String, color: String)] = []
    var slides: [Slide] = []
    /// Running orders by section index.
    var arrangements: [(name: String, sections: [Int])] = []
    var authors: [String] = []
    var copyright: String?
    var ccli: String?
    var key: String?
    var source: String

    mutating func section(_ name: String) -> Int {
        if let index = sections.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return index }
        sections.append((name, SongSection.color(for: name)))
        return sections.count - 1
    }

    /// The presentation as a document for add_presentation.
    func item(section: String) -> JSONRecord {
        let sectionIDs = sections.map { _ in UUID().uuidString }
        let slideRecords: [JSONRecord] = slides.map { slide in
            var record: JSONRecord = ["id": UUID().uuidString, "label": slide.label.isEmpty ? "Slide" : slide.label, "theme": "ink", "triggersTheme": false,
                                      "objects": slide.text.isEmpty ? [] : [["id": UUID().uuidString, "text": slide.text, "x": 0.5, "y": 0.5, "z": 0, "color": "#FFFFFF",
                                                                             "font_size": 72, "animation": "none", "duration": 0.5]]]
            if let index = slide.section, sectionIDs.indices.contains(index) { record["groupID"] = sectionIDs[index] }
            if let notes = slide.notes, !notes.isEmpty { record["stageNotes"] = notes }
            if let chords = slide.chords, !chords.isEmpty { record["chords"] = chords }
            return record
        }
        var item: JSONRecord = ["id": UUID().uuidString, "title": title, "section": section, "kind": kind.rawValue, "slides": slideRecords]
        if !sections.isEmpty { item["sections"] = sections.enumerated().map { ["id": sectionIDs[$0.offset], "name": $0.element.name, "color": $0.element.color] } }
        let arrangementRecords: [JSONRecord] = arrangements.compactMap { arrangement in
            let ids = arrangement.sections.compactMap { sectionIDs.indices.contains($0) ? sectionIDs[$0] : nil }
            return ids.isEmpty ? nil : ["id": UUID().uuidString, "name": arrangement.name, "sectionIDs": ids]
        }
        if !arrangementRecords.isEmpty {
            item["arrangements"] = arrangementRecords
            item["arrangementID"] = arrangementRecords[0]["id"]
        }
        if let key { item["chartKey"] = key }
        if kind == .song, !authors.isEmpty || copyright != nil || ccli != nil {
            var credits: JSONRecord = ["authors": authors, "source": source]
            credits["copyright"] = copyright
            credits["ccliNumber"] = ccli
            item["songCredits"] = credits
        }
        return item
    }
}

/// Songs sent as text, which need no files, so they can be added on a computer or in the cloud.
@MainActor
enum SongTextImport {
    static let destination = CommandField("destination", "string", "service adds the presentations to the open service; library saves them for reuse. Defaults to service.", required: false, choices: ["service", "library"])
    static let result = CommandField.structure([
        CommandField("imported", "array", "Presentations made, with their IDs.", items: ["type": "object"]),
        CommandField("skipped", "array", "Files that could not be read, and why.", items: ["type": "object"])
    ])

    static func register(in store: StudioStore) {
        store.registerNativeTool(name: "import_chordpro_text", description: "Make a song from ChordPro text: directives for the title, key and sections, and chords in brackets before the syllables they land on. Each slide keeps its chords for the stage chord chart.",
                                 inputs: CommandField.structure([CommandField("text", "string", "ChordPro text."), CommandField("title", "string", "Title if the text has none.", required: false),
                                                                 destination, CommandField("lines_per_slide", "integer", "Lines on each slide. Defaults to 2.", required: false, min: 1, max: 8)]),
                                 outputSchema: result) { args in
            let song = SongTextImport.chordPro(args["text"] as? String ?? "", title: args["title"] as? String ?? "Song", linesPerSlide: (args["lines_per_slide"] as? NSNumber)?.intValue ?? 2)
            guard !song.slides.isEmpty else { throw StudioError("The text has no lyrics.") }
            return ["imported": [try add(song, to: args["destination"] as? String ?? "service", section: nil, store: store)], "skipped": []]
        }
    }

    @discardableResult
    static func add(_ song: ImportedPresentation, to destination: String, section: String?, store: StudioStore) throws -> JSONRecord {
        let item = song.item(section: section ?? store.service.items.last?.section ?? (song.kind == .song ? "Worship" : "Service"))
        if destination == "library" {
            let result = try store.perform("add_library_presentation", ["item": item])
            return ["title": song.title, "presentation_id": result["presentation_id"] ?? "", "slides": song.slides.count]
        }
        try store.perform("add_presentation", ["item": item])
        return ["title": song.title, "item_id": item["id"] ?? "", "slides": song.slides.count]
    }

    // MARK: ChordPro

    /// A ChordPro chart: directives for the title, key and sections, chords in brackets before their syllables.
    /// Blank lines start a new slide; longer stanzas are split into slides of `linesPerSlide` lines.
    nonisolated static func chordPro(_ text: String, title fallback: String, linesPerSlide: Int = 2) -> ImportedPresentation {
        var result = ImportedPresentation(title: fallback, source: "ChordPro")
        var current: Int?
        var currentName = "Verse"
        var stanza: [String] = []
        var counts: [Int: Int] = [:]
        func flush() {
            let lines = stanza.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            stanza = []
            guard !lines.isEmpty else { return }
            let section = current ?? result.section(currentName)
            current = section
            for start in stride(from: 0, to: lines.count, by: max(1, linesPerSlide)) {
                let chunk = Array(lines[start..<min(lines.count, start + linesPerSlide)])
                counts[section, default: 0] += 1
                let number = counts[section]!
                let name = result.sections[section].name
                result.slides.append(.init(label: number == 1 ? name : "\(name) (\(number))", text: chunk.map(Chords.words).joined(separator: "\n"),
                                           section: section, chords: chunk.contains { $0.contains("[") } ? chunk.joined(separator: "\n") : nil))
            }
        }
        func start(_ name: String) {
            flush()
            currentName = name
            current = result.section(name)
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("{"), line.hasSuffix("}") {
                let body = String(line.dropFirst().dropLast())
                let parts = body.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                let directive = parts[0].lowercased(), value = parts.count > 1 ? parts[1] : ""
                switch directive {
                case "title", "t": result.title = value
                case "artist", "subtitle", "st", "composer", "lyricist": if !value.isEmpty, !result.authors.contains(value) { result.authors.append(value) }
                case "key": result.key = value
                case "copyright": result.copyright = value
                case "ccli", "ccli_song_number": result.ccli = value
                case "comment", "c", "comment_bold", "cb", "comment_italic", "ci": if !value.isEmpty { start(value) }
                case "start_of_chorus", "soc": start(value.isEmpty ? "Chorus" : value)
                case "start_of_verse", "sov": start(value.isEmpty ? "Verse" : value)
                case "start_of_bridge", "sob": start(value.isEmpty ? "Bridge" : value)
                case "end_of_chorus", "eoc", "end_of_verse", "eov", "end_of_bridge", "eob": flush()
                default: break
                }
                continue
            }
            // A line that is only a section name ("Chorus", "Verse 2:", "[Bridge]") starts a section.
            let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: "[]:"))
            if !line.isEmpty, SongSection.looksLikeSection(bare), bare.count <= 24, Chords.parts(bare) == nil || bare.contains(" ") {
                start(bare)
                continue
            }
            if line.isEmpty { flush() } else { stanza.append(line) }
        }
        flush()
        return result
    }
}
