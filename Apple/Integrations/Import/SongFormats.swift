import Foundation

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
