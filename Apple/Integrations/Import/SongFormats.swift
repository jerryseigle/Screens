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

enum SongFormats {
    // MARK: ProPresenter 7

    /// A ProPresenter 7 presentation, read from its protobuf structure without a schema: slides are the cues
    /// that carry words, groups are the messages that name cues, and arrangements are those that name groups.
    static func proPresenter7(_ data: Data, title: String) throws -> ImportedPresentation {
        guard let root = FileFormats.message(data) else { throw StudioError("\(title) is not a ProPresenter 7 presentation.") }
        var result = ImportedPresentation(title: title, source: "ProPresenter 7")
        // Cues: direct children with their own UUID and words.
        var cues: [(uuid: String, text: String, notes: String?)] = []
        for child in root.children() {
            guard let uuid = child.ownUUID else { continue }
            let texts = child.rtf.map(FileFormats.plainText(fromRTF:)).filter { !$0.isEmpty }
            guard !texts.isEmpty else { continue }
            var unique: [String] = []
            for text in texts where !unique.contains(text) { unique.append(text) }
            cues.append((uuid, unique[0], unique.count > 1 ? unique.dropFirst().joined(separator: "\n") : nil))
        }
        guard !cues.isEmpty else { throw StudioError("\(title) has no slides with words.") }
        let cueIndex = Dictionary(cues.enumerated().map { ($1.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        // Groups: children that name cues, in their order.
        var groups: [(uuid: String?, name: String, cues: [Int])] = []
        for child in root.children() where child.ownUUID.map({ cueIndex[$0] == nil }) ?? true {
            let referenced = child.uuids.compactMap { cueIndex[$0] }
            guard !referenced.isEmpty, referenced.count < cues.count + 1, let name = child.names.first(where: { $0.count <= 40 }) else { continue }
            let own = child.uuids.first { cueIndex[$0] == nil }
            groups.append((own, name, referenced))
        }
        var used = Set<Int>()
        if groups.isEmpty {
            for (number, cue) in cues.enumerated() { result.slides.append(.init(label: "Slide \(number + 1)", text: cue.text, notes: cue.notes)) }
        } else {
            for group in groups {
                let section = result.section(group.name)
                for (number, index) in group.cues.enumerated() where !used.contains(index) {
                    used.insert(index)
                    result.slides.append(.init(label: number == 0 ? group.name : "\(group.name) (\(number + 1))", text: cues[index].text, section: section, notes: cues[index].notes))
                }
            }
            for (index, cue) in cues.enumerated() where !used.contains(index) { result.slides.append(.init(label: "Slide", text: cue.text, notes: cue.notes)) }
            // Arrangements: children that name groups, repeats allowed.
            let groupIndex = Dictionary(groups.enumerated().compactMap { offset, group in group.uuid.map { ($0, result.section(group.name)) } }, uniquingKeysWith: { a, _ in a })
            for child in root.children() {
                let order = child.uuids.compactMap { groupIndex[$0] }
                guard order.count >= 2, let name = child.names.first(where: { $0.count <= 40 && !groups.map(\.name).contains($0) }) else { continue }
                result.arrangements.append((name, order))
            }
        }
        result.kind = result.sections.contains { SongSection.looksLikeSection($0.name) } ? .song : .message
        return result
    }

    // MARK: ProPresenter 6

    /// A ProPresenter 6 presentation: XML with groups, slides, their text (RTF or plain, base64) and arrangements.
    static func proPresenter6(_ data: Data, title: String) throws -> ImportedPresentation {
        let reader = ProPresenter6Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw StudioError("\(title) is not a ProPresenter 6 presentation.") }
        var result = ImportedPresentation(title: reader.title ?? title, source: "ProPresenter 6")
        result.authors = reader.artist.map { [$0] } ?? []
        result.copyright = reader.copyright
        result.ccli = reader.ccli
        var groupSections: [String: Int] = [:]
        for group in reader.groups {
            let section = result.section(group.name.isEmpty ? "Slides" : group.name)
            if let color = group.color { result.sections[section].color = color }
            groupSections[group.uuid] = section
            for (number, slide) in group.slides.enumerated() {
                let label = slide.label.isEmpty ? (number == 0 ? group.name : "\(group.name) (\(number + 1))") : slide.label
                result.slides.append(.init(label: label, text: slide.text, section: section, notes: slide.notes))
            }
        }
        for arrangement in reader.arrangements {
            let order = arrangement.groups.compactMap { groupSections[$0] }
            if !order.isEmpty { result.arrangements.append((arrangement.name, order)) }
        }
        guard !result.slides.isEmpty else { throw StudioError("\(title) has no slides.") }
        result.kind = result.sections.contains { SongSection.looksLikeSection($0.name) } ? .song : .message
        return result
    }

    private final class ProPresenter6Reader: NSObject, XMLParserDelegate {
        struct Slide { var label = ""; var notes: String?; var text = "" }
        struct Group { var uuid = ""; var name = ""; var color: String?; var slides: [Slide] = [] }
        var title: String?, artist: String?, copyright: String?, ccli: String?
        var groups: [Group] = []
        var arrangements: [(name: String, groups: [String])] = []
        private var inArrangement = false
        private var stringName: String?
        private var buffer = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "RVPresentationDocument":
                title = attributes["CCLISongTitle"].flatMap { $0.isEmpty ? nil : $0 }
                artist = attributes["CCLIArtistCredits"].flatMap { $0.isEmpty ? nil : $0 }
                copyright = attributes["CCLICopyrightYear"].flatMap { $0.isEmpty ? nil : $0 }.map { year in [year, attributes["CCLIPublisher"]].compactMap { $0 }.joined(separator: " ") }
                ccli = attributes["CCLISongNumber"].flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
            case "RVSlideGrouping":
                var group = Group(uuid: attributes["uuid"] ?? UUID().uuidString, name: attributes["name"] ?? "")
                if let parts = attributes["color"]?.split(separator: " ").compactMap({ Double($0) }), parts.count >= 3 {
                    group.color = String(format: "#%02X%02X%02X", Int(parts[0] * 255), Int(parts[1] * 255), Int(parts[2] * 255))
                }
                groups.append(group)
            case "RVDisplaySlide":
                guard !groups.isEmpty else { groups.append(Group(name: "Slides")); break }
                groups[groups.count - 1].slides.append(Slide(label: attributes["label"] ?? "", notes: attributes["notes"].flatMap { $0.isEmpty ? nil : $0 }))
            case "RVSongArrangement":
                inArrangement = true
                arrangements.append((attributes["name"] ?? "Arrangement", []))
            case "NSString":
                stringName = attributes["rvXMLIvarName"] ?? (inArrangement ? "group" : nil)
                buffer = ""
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { if stringName != nil { buffer += string } }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "RVSongArrangement" { inArrangement = false }
            guard name == "NSString", let kind = stringName else { return }
            stringName = nil
            let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if inArrangement { if !arrangements.isEmpty, !value.isEmpty { arrangements[arrangements.count - 1].groups.append(value) }; return }
            guard !groups.isEmpty, !groups[groups.count - 1].slides.isEmpty, let decoded = Data(base64Encoded: value) else { return }
            var text = ""
            if kind == "RTFData" { text = FileFormats.plainText(fromRTF: decoded) }
            else if kind == "PlainText" { text = String(data: decoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            guard !text.isEmpty else { return }
            var slide = groups[groups.count - 1].slides.removeLast()
            // A slide's RTF and plain copies hold the same words; keep one copy of each text box.
            if !slide.text.components(separatedBy: "\n").contains(text) { slide.text = slide.text.isEmpty ? text : slide.text + "\n" + text }
            groups[groups.count - 1].slides.append(slide)
        }
    }

    // MARK: OpenLyrics

    static func openLyrics(_ data: Data, title: String) throws -> ImportedPresentation {
        let reader = OpenLyricsReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), !reader.verses.isEmpty else { throw StudioError("\(title) is not an OpenLyrics song.") }
        var result = ImportedPresentation(title: reader.title ?? title, source: "OpenLyrics")
        result.authors = reader.authors
        result.copyright = reader.copyright
        result.ccli = reader.ccli
        result.key = reader.key
        func sectionName(_ code: String) -> String {
            let letter = code.prefix(1).lowercased(), number = code.dropFirst().filter(\.isNumber)
            let base = ["v": "Verse", "c": "Chorus", "b": "Bridge", "p": "Pre-Chorus", "e": "Ending", "i": "Intro", "o": "Other"][letter] ?? code.capitalized
            return number.isEmpty ? base : base + " " + number
        }
        var sectionsByCode: [String: Int] = [:]
        for verse in reader.verses {
            let name = sectionName(verse.name)
            let section = result.section(name)
            sectionsByCode[verse.name.lowercased()] = section
            for (number, lines) in verse.slides.enumerated() {
                result.slides.append(.init(label: number == 0 ? name : "\(name) (\(number + 1))", text: Chords.words(lines).trimmingCharacters(in: .whitespacesAndNewlines),
                                           section: section, chords: lines.contains("[") ? lines : nil))
            }
        }
        if let order = reader.verseOrder {
            let sequence = order.split(separator: " ").compactMap { sectionsByCode[$0.lowercased()] }
            if !sequence.isEmpty { result.arrangements.append(("Song order", sequence)) }
        }
        return result
    }

    private final class OpenLyricsReader: NSObject, XMLParserDelegate {
        var title: String?, copyright: String?, ccli: String?, key: String?, verseOrder: String?
        var authors: [String] = []
        var verses: [(name: String, slides: [String])] = []
        private var path: [String] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            path.append(name)
            switch name {
            case "verse": verses.append((attributes["name"] ?? "v\(verses.count + 1)", []))
            case "lines": text = ""
            case "br": text += "\n"
            case "chord": if path.contains("lines") { text += "[" + (attributes["name"] ?? attributes["root"] ?? "") + "]" }
            default: text = path.contains("lines") ? text : ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if path.contains("lines") { text += string.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ") } else { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "lines":
                if !verses.isEmpty { verses[verses.count - 1].slides.append(text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)) }
            case "title": if title == nil { title = value }
            case "author": if !value.isEmpty { authors.append(value) }
            case "copyright": copyright = value
            case "ccliNo": ccli = value
            case "key": key = value
            case "verseOrder": verseOrder = value
            default: break
            }
            path.removeLast()
            if !path.contains("lines") { text = "" }
        }
    }

    // MARK: ChordPro

    /// A ChordPro chart: directives for the title, key and sections, chords in brackets before their syllables.
    /// Blank lines start a new slide; longer stanzas are split into slides of `linesPerSlide` lines.
    static func chordPro(_ text: String, title fallback: String, linesPerSlide: Int = 2) -> ImportedPresentation {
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

    // MARK: Keynote

    /// A Keynote document's slides: each slide's words, in the order the document lists them, with presenter notes.
    static func keynote(_ url: URL) throws -> ImportedPresentation {
        let folder = try FileFormats.unpack(url)
        let index = folder.appendingPathComponent("Index")
        let files = ((try? FileManager.default.contentsOfDirectory(at: index, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Slide") && $0.pathExtension == "iwa" }
        guard !files.isEmpty else { throw StudioError("\(url.lastPathComponent) has no slides Screens can read. Export it from Keynote as images or a PDF instead.") }
        // The document refers to each slide by the number in its file name; the order of those references is the slide order.
        let document = (try? FileFormats.iwa(index.appendingPathComponent("Document.iwa"))) ?? Data()
        func number(_ file: URL) -> UInt64 { UInt64(file.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? "") ?? 0 }
        func position(_ value: UInt64) -> Int {
            var bytes: [UInt8] = []
            var rest = value
            repeat { var byte = UInt8(rest & 0x7F); rest >>= 7; if rest > 0 { byte |= 0x80 }; bytes.append(byte) } while rest > 0
            return document.range(of: Data([0x08] + bytes))?.lowerBound ?? Int.max
        }
        let ordered = files.sorted { a, b in
            let (pa, pb) = (position(number(a)), position(number(b)))
            return pa != pb ? pa < pb : number(a) < number(b)
        }
        var result = ImportedPresentation(title: url.deletingPathExtension().lastPathComponent, kind: .message, source: "Keynote")
        for (number, file) in ordered.enumerated() {
            guard let data = try? FileFormats.iwa(file) else { continue }
            let texts = FileFormats.iworkText(data)
            let words = texts.filter { $0.kind != 4 }.map(\.text)
            let notes = texts.filter { $0.kind == 4 }.map(\.text).joined(separator: "\n")
            guard !words.isEmpty || !notes.isEmpty else { continue }
            result.slides.append(.init(label: words.first.map { String($0.prefix(30)).components(separatedBy: "\n")[0] } ?? "Slide \(number + 1)",
                                       text: words.joined(separator: "\n"), notes: notes.isEmpty ? nil : notes))
        }
        guard !result.slides.isEmpty else { throw StudioError("\(url.lastPathComponent) has no words Screens can read. Export it from Keynote as images or a PDF instead.") }
        return result
    }
}
