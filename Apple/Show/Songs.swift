import Foundation

/// A named, colored part of a song, such as Verse 1 or Chorus. Slides belong to a section through their groupID.
struct SongSection: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var color: String

    var record: JSONRecord { ["id": id, "name": name, "color": color] }

    /// Colors churches expect for each kind of section, so a song reads at a glance.
    static func color(for name: String) -> String {
        let lower = name.lowercased()
        if lower.hasPrefix("verse") { return "#3B82F6" }
        if lower.hasPrefix("pre") { return "#14B8A6" }
        if lower.hasPrefix("chorus") || lower.hasPrefix("refrain") { return "#EF4444" }
        if lower.hasPrefix("bridge") { return "#A855F7" }
        if lower.hasPrefix("tag") || lower.hasPrefix("vamp") { return "#F59E0B" }
        if lower.hasPrefix("intro") || lower.hasPrefix("outro") || lower.hasPrefix("ending") || lower.hasPrefix("instrumental") || lower.hasPrefix("interlude") { return "#64748B" }
        if lower.hasPrefix("title") { return "#0EA5E9" }
        return "#22C55E"
    }

    /// Names that start a section when slides are grouped by their labels.
    static func looksLikeSection(_ label: String) -> Bool {
        let lower = label.lowercased()
        return ["verse", "chorus", "pre-chorus", "pre chorus", "prechorus", "bridge", "tag", "vamp", "intro", "outro", "ending", "refrain", "interlude", "instrumental", "title", "turnaround"].contains { lower.hasPrefix($0) }
    }
}

/// One running order built from a song's sections, which may repeat: Verse 1, Chorus, Verse 2, Chorus, Bridge, Chorus.
struct SongArrangement: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var sectionIDs: [String]
    var record: JSONRecord { ["id": id, "name": name, "section_ids": sectionIDs] }
}

/// Objects revealed one Next press at a time, such as sermon points.
struct SlideBuild: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var objectIDs: [String]
    var animation: TextAnimation?
    var record: JSONRecord {
        var result: JSONRecord = ["id": id, "object_ids": objectIDs]
        result["animation"] = animation?.rawValue
        return result
    }
    static let schema = CommandField.structure([
        CommandField("id", "string", "Build ID. Omit for a new one.", required: false),
        CommandField("object_ids", "array", "Objects that appear together on this press.", items: ["type": "string"]),
        CommandField("animation", "string", "How they come in. Defaults to each object's own entrance.", required: false, choices: TextAnimation.allCases.map(\.rawValue))
    ])
}

/// Formatting on part of a text box's words: bold, italic, underline, strikethrough, a color, a highlight,
/// a size or a font. The words stay plain text; the spans lie over them and follow edits.
struct TextSpan: Codable, Equatable {
    var start: Int
    var length: Int
    var bold: Bool?
    var italic: Bool?
    var underline: Bool?
    var strikethrough: Bool?
    var color: String?
    var highlight: String?
    /// Size relative to the box's font size, 0.25 to 4.
    var scale: Double?
    var fontFamily: String?

    var isEmpty: Bool { bold == nil && italic == nil && underline == nil && strikethrough == nil && color == nil && highlight == nil && scale == nil && fontFamily == nil }
    var end: Int { start + length }

    /// Takes on every attribute the other span sets, keeping the rest.
    mutating func merge(_ other: TextSpan) {
        bold = other.bold ?? bold; italic = other.italic ?? italic; underline = other.underline ?? underline
        strikethrough = other.strikethrough ?? strikethrough; color = other.color ?? color; highlight = other.highlight ?? highlight
        scale = other.scale ?? scale; fontFamily = other.fontFamily ?? fontFamily
    }

    func looksLike(_ other: TextSpan) -> Bool {
        var a = self, b = other
        a.start = 0; a.length = 0; b.start = 0; b.length = 0
        return a == b
    }

    /// The look each character ends up with when spans overlap: later spans win attribute by attribute, so bold
    /// then italic gives bold italic. Returns separate runs in order, with neighbours that look alike joined.
    static func resolved(_ spans: [TextSpan], count: Int) -> [TextSpan] {
        guard !spans.isEmpty, count > 0 else { return [] }
        var cuts: Set<Int> = [0, count]
        for span in spans { cuts.insert(max(0, min(count, span.start))); cuts.insert(max(0, min(count, span.end))) }
        let points = cuts.sorted()
        var runs: [TextSpan] = []
        for (lower, upper) in zip(points, points.dropFirst()) where lower < upper {
            var run = TextSpan(start: lower, length: upper - lower)
            for span in spans where span.start <= lower && span.end >= upper { run.merge(span) }
            guard !run.isEmpty else { continue }
            if let last = runs.last, last.end == lower, last.looksLike(run) { runs[runs.count - 1].length += run.length } else { runs.append(run) }
        }
        return runs
    }

    /// Runs covering every character from 0 to `count`, plain words included as empty runs.
    static func covering(_ spans: [TextSpan], count: Int) -> [TextSpan] {
        var pieces: [TextSpan] = []
        var cursor = 0
        for run in resolved(spans, count: count) {
            if run.start > cursor { pieces.append(TextSpan(start: cursor, length: run.start - cursor)) }
            pieces.append(run)
            cursor = run.end
        }
        if cursor < count { pieces.append(TextSpan(start: cursor, length: count - cursor)) }
        return pieces
    }

    /// The runs that lie over part of the words, cut to that part.
    static func look(of spans: [TextSpan], start: Int, length: Int, count: Int) -> [TextSpan] {
        covering(spans, count: count).compactMap { piece in
            let lower = max(piece.start, start), upper = min(piece.end, start + length)
            guard lower < upper else { return nil }
            var part = piece
            part.start = lower; part.length = upper - lower
            return part
        }
    }

    /// Changes the look of part of the words. Removing an attribute (setting it to nil) really removes it, and the
    /// result is stored as separate runs, so formatting the same words again never piles up spans.
    static func applying(_ spans: [TextSpan], start: Int, length: Int, count: Int, change: (inout TextSpan) -> Void) -> [TextSpan] {
        let end = start + length
        var result: [TextSpan] = []
        for piece in covering(spans, count: count) {
            for (lower, upper) in [(piece.start, min(piece.end, start)), (max(piece.start, start), min(piece.end, end)), (max(piece.start, end), piece.end)] where lower < upper {
                var part = piece
                part.start = lower; part.length = upper - lower
                if lower >= start && upper <= end { change(&part) }
                result.append(part)
            }
        }
        return resolved(result, count: count)
    }

    var record: JSONRecord {
        var result: JSONRecord = ["start": start, "length": length]
        result["bold"] = bold; result["italic"] = italic; result["underline"] = underline; result["strikethrough"] = strikethrough
        result["color"] = color; result["highlight"] = highlight; result["scale"] = scale; result["font_family"] = fontFamily
        return result
    }

    static let formatFields: [CommandField] = [
        CommandField("bold", "boolean", "Bold. false turns it off.", required: false),
        CommandField("italic", "boolean", "Italic.", required: false),
        CommandField("underline", "boolean", "Underline.", required: false),
        CommandField("strikethrough", "boolean", "Strike through.", required: false),
        CommandField("color", "string", "Six-digit text color. An empty string removes it.", required: false),
        CommandField("highlight", "string", "Six-digit highlight color behind the words. An empty string removes it.", required: false),
        CommandField("scale", "number", "Size relative to the box's text size. 1 removes it.", required: false, min: 0.25, max: 4),
        CommandField("font_family", "string", "Font family from list_font_families. An empty string removes it.", required: false)
    ]

    func validate(textLength: Int) throws {
        guard start >= 0, length > 0, start + length <= textLength else { throw StudioError("The formatted range must be inside the words.") }
        for value in [color, highlight].compactMap({ $0 }) {
            guard value.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw StudioError("Use six-digit hex colors for formatted words.") }
        }
        if let scale { guard (0.25...4).contains(scale) else { throw StudioError("Formatted size must be 0.25 to 4 times the box's size.") } }
    }

    /// Spans after the words change from `old` to `new`: kept words keep their look, new words take the look before them.
    static func adjust(_ spans: [TextSpan], from old: String, to new: String) -> [TextSpan] {
        guard old != new else { return spans }
        let a = Array(old), b = Array(new)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let removedEnd = a.count - suffix
        let delta = b.count - a.count
        return spans.compactMap { span in
            var span = span
            let end = span.start + span.length
            if end <= prefix { return span }
            if span.start >= removedEnd { span.start += delta; return span }
            // The edit touches this span: keep the parts outside the changed words, stretched over new words typed inside it.
            let newStart = min(span.start, prefix)
            let newEnd = max(prefix, end >= removedEnd ? end + delta : min(end, prefix + max(0, b.count - prefix - suffix)))
            span.start = newStart
            span.length = newEnd - newStart
            return span.length > 0 && span.start + span.length <= b.count ? span : nil
        }
    }
}

/// Chords, keys and Nashville numbers.
enum Chords {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
    /// Keys whose chords are spelled with flats.
    static let flatKeys: Set<String> = ["F", "Bb", "Eb", "Ab", "Db", "Gb", "Dm", "Gm", "Cm", "Fm", "Bbm", "Ebm"]

    static func pitch(_ note: String) -> Int? {
        guard let first = note.first, "ABCDEFG".contains(first) else { return nil }
        var value = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][String(first)]!
        for accidental in note.dropFirst() {
            if accidental == "#" || accidental == "♯" { value += 1 } else if accidental == "b" || accidental == "♭" { value -= 1 } else { break }
        }
        return (value + 12) % 12
    }

    /// Splits a chord into its root, what follows the root, and the bass note after a slash.
    static func parts(_ chord: String) -> (root: String, quality: String, bass: String?)? {
        let pieces = chord.split(separator: "/", maxSplits: 1).map(String.init)
        guard let head = pieces.first, let first = head.first, "ABCDEFG".contains(first) else { return nil }
        var root = String(first)
        var rest = head.dropFirst()
        if let accidental = rest.first, "#b♯♭".contains(accidental) { root.append(accidental); rest = rest.dropFirst() }
        let bass = pieces.count > 1 && pitch(pieces[1]) != nil ? pieces[1] : nil
        return (root, String(rest), bass)
    }

    static func name(_ pitch: Int, flats: Bool) -> String { (flats ? self.flats : sharps)[(pitch % 12 + 12) % 12] }

    static func transpose(_ chord: String, by semitones: Int, toKey key: String?) -> String {
        guard let (root, quality, bass) = parts(chord), let value = pitch(root) else { return chord }
        let useFlats = key.map { flatKeys.contains($0) } ?? root.contains("b")
        var result = name(value + semitones, flats: useFlats) + quality
        if let bass, let bassPitch = pitch(bass) { result += "/" + name(bassPitch + semitones, flats: useFlats) }
        return result
    }

    static func semitones(from: String, to: String) -> Int? {
        guard let a = pitch(from), let b = pitch(to) else { return nil }
        return ((b - a) % 12 + 12) % 12
    }

    /// The chord as a number in the key: 1, 4, 5, 6m, 2m/5. Accidentals show as ♭ and ♯.
    static func nashville(_ chord: String, key: String) -> String {
        guard let (root, quality, bass) = parts(chord), let value = pitch(root), let keyPitch = pitch(key) else { return chord }
        func number(_ pitch: Int) -> String {
            let interval = ((pitch - keyPitch) % 12 + 12) % 12
            return ["1", "♭2", "2", "♭3", "3", "4", "♯4", "5", "♭6", "6", "♭7", "7"][interval]
        }
        var result = number(value) + quality
        if let bass, let bassPitch = pitch(bass) { result += "/" + number(bassPitch) }
        return result
    }

    /// Every chord in a ChordPro line moved by `semitones`, or written as numbers when `nashvilleKey` is given.
    static func rewrite(_ line: String, semitones: Int, key: String?, nashvilleKey: String? = nil) -> String {
        var result = ""
        var chord: String?
        for character in line {
            if character == "[" { chord = "" }
            else if character == "]", let current = chord {
                // Numbers come from the chord in the key it is played in, so they match the key they are counted from.
                let moved = transpose(current, by: semitones, toKey: key)
                let rewritten = nashvilleKey.map { nashville(moved, key: $0) } ?? moved
                result += "[" + rewritten + "]"
                chord = nil
            } else if chord != nil { chord?.append(character) }
            else { result.append(character) }
        }
        return result
    }

    /// A ChordPro line as chords placed above their syllables: (chord, offset in the words) and the plain words.
    static func placed(_ line: String) -> (chords: [(String, Int)], words: String) {
        var words = "", chords: [(String, Int)] = [], chord: String?
        for character in line {
            if character == "[" { chord = "" }
            else if character == "]", let current = chord { chords.append((current, words.count)); chord = nil }
            else if chord != nil { chord?.append(character) }
            else { words.append(character) }
        }
        return (chords, words)
    }

    /// Chords written above the words in monospaced lines, as a band reads a chart.
    static func chart(_ text: String, semitones: Int = 0, key: String? = nil, nashvilleKey: String? = nil) -> String {
        text.components(separatedBy: "\n").map { line in
            let (chords, words) = placed(rewrite(line, semitones: semitones, key: key, nashvilleKey: nashvilleKey))
            guard !chords.isEmpty else { return words }
            var above = ""
            for (chord, offset) in chords {
                if above.count < offset { above += String(repeating: " ", count: offset - above.count) }
                else if !above.isEmpty { above += " " }
                above += chord
            }
            return above + "\n" + words
        }.joined(separator: "\n")
    }

    /// The words of a ChordPro line with the chords taken out.
    static func words(_ line: String) -> String { placed(line).words }
}

extension StudioSession {
    /// Every slide of the service in play order, with occurrences for repeated sections.
    var servicePlayOrder: [(slideID: String, occurrence: Int)] {
        service.items.flatMap { item in item.playOrder.map { (item.slides[$0.slideIndex].id, $0.occurrence) } }
    }

    func sectionIndex(_ name: String, in item: ServiceItem) -> String? {
        let sections = item.sections ?? []
        if let match = sections.first(where: { $0.id == name }) { return match.id }
        let wanted = name.trimmingCharacters(in: .whitespaces)
        return sections.first { $0.name.localizedCaseInsensitiveCompare(wanted) == .orderedSame }?.id
            ?? sections.first { $0.name.lowercased().hasPrefix(wanted.lowercased()) }?.id
    }
}

extension ShowCommands {
    static let songItem = CommandField("item_id", "string", "Presentation ID from get_service.")
    static let sectionsSchema = CommandField.structure([
        CommandField("id", "string", "Section ID. Omit for a new one.", required: false),
        CommandField("name", "string", "Section name, such as Verse 1 or Chorus."),
        CommandField("color", "string", "Six-digit color. Omit for the usual color for its name.", required: false)
    ])

    /// The master's places for a command result: each section where it is written, with its slides.
    static func masterRecords(_ item: ServiceItem) -> [JSONRecord] {
        item.masterPasses.compactMap { pass in
            pass.sectionID.map { id in
                ["section_id": id, "name": item.sections?.first { $0.id == id }?.name ?? "",
                 "slide_ids": pass.entries.map { item.slides[$0.slideIndex].id }]
            }
        }
    }

    static let songCommands: [CommandDefinition] = [
        CommandDefinition("list_song_sections", "List a presentation's sections, the master (the sections in the order the slides are written, as the arrangement bar's Sections row shows them), its arrangements, the chosen arrangement and the play order it gives.", [songItem],
                          result: CommandField.structure([
                            CommandField("sections", "array", "Sections.", items: sectionsSchema),
                            CommandField("master", "array", "The master's sections in order, once for each place a section is written, with their slides.", items: ["type": "object"]),
                            CommandField("arrangements", "array", "Arrangements.", items: ["type": "object"]),
                            CommandField("arrangement_id", "string", "Chosen arrangement.", required: false),
                            CommandField("play_order", "array", "Slides in play order.", items: ["type": "object"]),
                            CommandField("slides", "array", "Each slide with its label, its section_id, own_label (the label it shows after its section, such as Instrumental, when it has one) and label_color (that label's saved color).", items: ["type": "object"])
                          ]), readOnly: true) { state, args in
            let item = state.session.service.items[try state.session.itemIndex(args.string("item_id"))]
            var result: JSONRecord = ["sections": (item.sections ?? []).map(\.record), "master": masterRecords(item), "arrangements": (item.arrangements ?? []).map(\.record),
                                      "play_order": item.playOrder.map { ["slide_id": item.slides[$0.slideIndex].id, "label": item.slides[$0.slideIndex].label, "occurrence": $0.occurrence] },
                                      "slides": item.slides.map { slide in
                                          var r: JSONRecord = ["slide_id": slide.id, "label": slide.label]
                                          r["section_id"] = slide.groupID
                                          // The label it shows after its section, such as Instrumental, and that label's saved color.
                                          r["own_label"] = item.ownLabel(of: slide)
                                          r["label_color"] = item.ownLabel(of: slide).flatMap(state.session.labelColor(for:))
                                          return r
                                      }]
            result["arrangement_id"] = item.arrangementID
            return result
        },
        CommandDefinition("set_song_sections", "Replace a presentation's sections. Slides keep their section by ID; a section removed here leaves its slides without one.",
                          [songItem, CommandField("sections", "array", "Every section, in order.", items: sectionsSchema)],
                          result: CommandField.structure([CommandField("sections", "array", "Sections with their IDs.", items: sectionsSchema)]), draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            let records = args.raw["sections"] as? [JSONRecord] ?? []
            let sections = try records.map { record -> SongSection in
                let name = (record["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                try StudioValidation.name(name, "Section name")
                let color = (record["color"] as? String) ?? state.session.sectionColor(for: name)
                guard color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw StudioError("Use a six-digit color for \(name).") }
                return SongSection(id: record["id"] as? String ?? UUID().uuidString, name: name, color: color.uppercased())
            }
            let ids = Set(sections.map(\.id))
            state.session.service.items[index].sections = sections.isEmpty ? nil : sections
            for slide in state.session.service.items[index].slides.indices where !(state.session.service.items[index].slides[slide].groupID.map(ids.contains) ?? true) {
                state.session.service.items[index].slides[slide].groupID = nil
            }
            for arrangement in (state.session.service.items[index].arrangements ?? []).indices {
                state.session.service.items[index].arrangements![arrangement].sectionIDs.removeAll { !ids.contains($0) }
            }
            return ["sections": sections.map(\.record)]
        },
        CommandDefinition("set_slide_section", "Put slides in a song section, or take them out of one.",
                          [CommandField("slide_ids", "array", "Slides to change.", items: ["type": "string"]), CommandField("section_id", "string", "Section from list_song_sections, or empty to remove.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let section = args.string("section_id")
            for id in args.strings("slide_ids") ?? [] {
                let location = try state.session.slideLocation(id)
                if !section.isEmpty, !(state.session.service.items[location.item].sections ?? []).contains(where: { $0.id == section }) {
                    throw StudioError("That section is not in this presentation.")
                }
                state.session.service.items[location.item].slides[location.slide].groupID = section.isEmpty ? nil : section
            }
            return ["ok": true]
        },
        CommandDefinition("group_song_by_labels", "Make sections from the slide labels, in any kind of presentation, so a slide labeled Chorus or Point 1 and the slides after it until the next such label form that section. Song words (Verse, Chorus, Bridge and the like) and saved section names always start one; outside songs any other label does too, except the plain Slide and saved labels such as Instrumental, which are cues rather than sections. Existing sections with the same names are reused.",
                          [songItem], result: CommandField.structure([CommandField("sections", "array", "Sections.", items: sectionsSchema)]), draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            var item = state.session.service.items[index]
            var sections = item.sections ?? []
            var current: String?
            for slide in item.slides.indices {
                let label = item.slides[slide].label.trimmingCharacters(in: .whitespaces)
                let name = label.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
                let saved = state.session.sectionsAndLabels
                let startsSection = SongSection.looksLikeSection(name) || saved.section(named: name) != nil
                    || (item.kind != .song && !name.matchesName(SectionsAndLabels.plainLabel) && saved.label(named: name) == nil)
                if startsSection || current == nil {
                    if let existing = sections.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { current = existing.id }
                    else {
                        let section = SongSection(name: name, color: state.session.sectionColor(for: name))
                        sections.append(section)
                        current = section.id
                    }
                }
                item.slides[slide].groupID = current
            }
            item.sections = sections
            state.session.service.items[index] = item
            return ["sections": sections.map(\.record)]
        },
        CommandDefinition("move_section", "Move a section and its slides to a new place in the master, the order the slides are written in and play when no arrangement is chosen, as dragging a section along the arrangement bar's Sections row does. Arrangements keep their own order.",
                          [songItem, CommandField("section", "string", "Section name or ID, such as Chorus or Bridge."),
                           CommandField("place", "integer", "Which time the section is written, counting from 1, when the master has it more than once. Defaults to 1.", required: false, min: 1),
                           CommandField("to_index", "integer", "Final zero-based position among the master's sections, as list_song_sections lists them under master.", min: 0)],
                          result: CommandField.structure([CommandField("master", "array", "The master's sections in their new order.", items: ["type": "object"])]), draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            var item = state.session.service.items[index]
            guard let section = state.session.sectionIndex(args.string("section"), in: item) else { throw StudioError("This presentation has no section called \(args.string("section")).") }
            let master = item.masterPasses
            let places = master.indices.filter { master[$0].sectionID == section }
            let place = args.integer("place", default: 1)
            guard places.indices.contains(place - 1) else {
                throw StudioError(places.isEmpty ? "That section has no slides in the master." : "The master has that section \(places.count == 1 ? "once" : "\(places.count) times").")
            }
            try item.moveMasterPlace(places[place - 1], to: args.integer("to_index", default: 0))
            state.session.service.items[index] = item
            return ["master": masterRecords(item)]
        },
        CommandDefinition("save_arrangement", "Create or change an arrangement: a running order of sections, which may repeat. Name sections by ID or by name. The arrangement bar above the slides runs this for every drag, repeat and removal.",
                          [songItem, CommandField("arrangement_id", "string", "Arrangement to change. Omit to create one.", required: false),
                           CommandField("name", "string", "Arrangement name, such as Sunday or Acoustic. Required for a new arrangement; omit to keep the current name.", required: false),
                           CommandField("sections", "array", "Sections in play order, by ID or name, repeats allowed. Omit to keep the current order, or for a new arrangement to start with the master.", required: false, items: ["type": "string"]),
                           CommandField("choose", "boolean", "Make it the arrangement that plays.", required: false)],
                          result: CommandField.structure([CommandField("arrangement_id", "string", "Arrangement.")]), draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            let item = state.session.service.items[index]
            var arrangements = item.arrangements ?? []
            let existing = args.optionalString("arrangement_id").flatMap { id in arrangements.firstIndex { $0.id == id } }
            if args.optionalString("arrangement_id") != nil, existing == nil { throw StudioError("Choose an arrangement of this presentation.") }
            let order = try args.strings("sections").map { names in
                try names.map { name -> String in
                    guard let id = state.session.sectionIndex(name, in: item) else { throw StudioError("This presentation has no section called \(name).") }
                    return id
                }
            } ?? existing.map { arrangements[$0].sectionIDs } ?? item.masterSectionOrder
            let name = (args.optionalString("name") ?? existing.map { arrangements[$0].name } ?? "").trimmingCharacters(in: .whitespaces)
            try StudioValidation.name(name, "Arrangement name")
            let id = existing.map { arrangements[$0].id } ?? UUID().uuidString
            if arrangements.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                throw StudioError("This presentation already has an arrangement called \(name). Choose another name.")
            }
            let arrangement = SongArrangement(id: id, name: name, sectionIDs: order)
            if let existing { arrangements[existing] = arrangement } else { arrangements.append(arrangement) }
            state.session.service.items[index].arrangements = arrangements
            if args.flag("choose") { state.session.service.items[index].arrangementID = id }
            return ["arrangement_id": id]
        },
        CommandDefinition("duplicate_arrangement", "Copy an arrangement under a new name, as Duplicate does in the arrangement menu, and choose the copy.",
                          [songItem, CommandField("arrangement_id", "string", "Arrangement to copy."),
                           CommandField("name", "string", "Name for the copy. Defaults to the arrangement's name followed by copy.", required: false)],
                          result: CommandField.structure([CommandField("arrangement_id", "string", "The copy.")]), draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            let item = state.session.service.items[index]
            guard let source = item.arrangements?.first(where: { $0.id == args.string("arrangement_id") }) else { throw StudioError("Choose an arrangement of this presentation.") }
            let name = args.optionalString("name")?.trimmingCharacters(in: .whitespaces) ?? item.uniqueArrangementName("\(source.name) copy")
            try StudioValidation.name(name, "Arrangement name")
            guard !(item.arrangements ?? []).contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                throw StudioError("This presentation already has an arrangement called \(name). Choose another name.")
            }
            let copy = SongArrangement(name: name, sectionIDs: source.sectionIDs)
            state.session.service.items[index].arrangements = (item.arrangements ?? []) + [copy]
            state.session.service.items[index].arrangementID = copy.id
            return ["arrangement_id": copy.id]
        },
        CommandDefinition("delete_arrangement", "Delete an arrangement. If it was chosen, the master plays.",
                          [songItem, CommandField("arrangement_id", "string", "Arrangement.")], result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            state.session.service.items[index].arrangements?.removeAll { $0.id == args.string("arrangement_id") }
            if state.session.service.items[index].arrangementID == args.string("arrangement_id") { state.session.service.items[index].arrangementID = nil }
            return ["ok": true]
        },
        CommandDefinition("choose_arrangement", "Choose the arrangement that plays, or the master (the slides in the order they are written) with an empty ID. This is the arrangement bar's menu and a service item's Arrangement menu.",
                          [songItem, CommandField("arrangement_id", "string", "Arrangement, or empty.")], result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            let id = args.string("arrangement_id")
            guard id.isEmpty || (state.session.service.items[index].arrangements ?? []).contains(where: { $0.id == id }) else { throw StudioError("Choose an arrangement of this presentation.") }
            state.session.service.items[index].arrangementID = id.isEmpty ? nil : id
            return ["ok": true]
        },
        CommandDefinition("go_to_section", "Jump to a song section on every following display, such as \"go to the chorus\": the next time that section comes in the play order, or its first slide.",
                          [CommandField("section", "string", "Section name or ID, such as Chorus or Bridge."),
                           CommandField("item_id", "string", "Presentation. Defaults to the one that is live, then the one selected.", required: false)],
                          result: CommandField.structure([PresentationCommands.slideID])) { state, args in
            let liveSlide = state.session.currentServicePlaybackSlideID
            let itemID = args.optionalString("item_id")
                ?? liveSlide.flatMap { id in state.session.service.items.first { $0.slides.contains { $0.id == id } }?.id }
                ?? state.session.selectedItemID ?? ""
            let item = state.session.service.items[try state.session.itemIndex(itemID)]
            guard let section = state.session.sectionIndex(args.string("section"), in: item) else { throw StudioError("This presentation has no section called \(args.string("section")).") }
            let order = item.playOrder
            let current = order.firstIndex { item.slides[$0.slideIndex].id == liveSlide && $0.occurrence == (state.session.servicePlayback?.occurrence ?? 1) }
            // Disabled slides never go live, so the section starts at its first slide that can.
            let starts: (Int) -> Bool = { item.slides[order[$0].slideIndex].groupID == section && !item.slides[order[$0].slideIndex].isDisabled }
            let target = order.indices.first { $0 > (current ?? -1) && starts($0) } ?? order.indices.first(where: starts)
            if let target {
                let slideID = item.slides[order[target].slideIndex].id
                _ = try state.session.takeServiceSlide(slideID)
                state.session.servicePlayback?.occurrence = order[target].occurrence
                return ["slide_id": slideID]
            }
            // A section the chosen arrangement leaves out can still be called, such as an extra chorus: go to its
            // first slide in the master, and Next carries on from there.
            guard let written = item.slides.first(where: { $0.groupID == section && !$0.isDisabled }) else {
                throw StudioError(item.slides.contains { $0.groupID == section } ? "Every slide in that section is disabled." : "That section has no slides.")
            }
            _ = try state.session.takeServiceSlide(written.id)
            state.session.servicePlayback?.occurrence = 1
            return ["slide_id": written.id]
        },
        CommandDefinition("set_song_key", "Set the key the band plays a song in. Chord charts on stage are shown in this key. With transpose_chart the stored chords are rewritten instead.",
                          [songItem, CommandField("key", "string", "Key such as G, Bb or F#m. An empty string shows the chart's own key."),
                           CommandField("chart_key", "string", "The key the chords are written in, if not already known.", required: false),
                           CommandField("transpose_chart", "boolean", "Rewrite the stored chords in the new key.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            let key = args.string("key")
            guard key.isEmpty || Chords.pitch(key) != nil else { throw StudioError("Write a key such as G, Bb or F#m.") }
            if let chart = args.optionalString("chart_key") {
                guard Chords.pitch(chart) != nil else { throw StudioError("Write the chart's key such as G or Bb.") }
                state.session.service.items[index].chartKey = chart
            }
            if args.flag("transpose_chart") {
                guard let from = state.session.service.items[index].chartKey, let shift = Chords.semitones(from: from, to: key) else {
                    throw StudioError("Give the chart's own key first with chart_key.")
                }
                for slide in state.session.service.items[index].slides.indices {
                    if let chords = state.session.service.items[index].slides[slide].chords {
                        state.session.service.items[index].slides[slide].chords = chords.components(separatedBy: "\n").map { Chords.rewrite($0, semitones: shift, key: key) }.joined(separator: "\n")
                    }
                }
                state.session.service.items[index].chartKey = key
                state.session.service.items[index].playingKey = nil
            } else {
                state.session.service.items[index].playingKey = key.isEmpty ? nil : key
            }
            return ["ok": true]
        },
        CommandDefinition("set_slide_chords", "Set a slide's chords in ChordPro form: the slide's words with each chord in brackets before the syllable it lands on, such as \"[G]Amazing [C]grace\". The slide's words stay as they are.",
                          [PresentationCommands.slideID, CommandField("chords", "string", "ChordPro lines. An empty string removes the chords.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            let chords = args.string("chords")
            state.session.service.items[location.item].slides[location.slide].chords = chords.isEmpty ? nil : chords
            return ["ok": true]
        },
        CommandDefinition("get_song_chart", "Read a song's chord chart, slide by slide, in its playing key or any key, as letters or Nashville numbers.",
                          [songItem, CommandField("key", "string", "Show it in this key. Defaults to the playing key.", required: false),
                           CommandField("style", "string", "letters or nashville.", required: false, choices: ["letters", "nashville"])],
                          result: CommandField.structure([CommandField("chart_key", "string", "Key the chords are written in.", required: false),
                                                          CommandField("key", "string", "Key shown.", required: false),
                                                          CommandField("slides", "array", "Each slide's chart.", items: ["type": "object"])]), readOnly: true) { state, args in
            let item = state.session.service.items[try state.session.itemIndex(args.string("item_id"))]
            let target = args.optionalString("key") ?? item.playingKey ?? item.chartKey
            let shift = item.chartKey.flatMap { from in target.flatMap { Chords.semitones(from: from, to: $0) } } ?? 0
            let nashville = args.string("style") == "nashville" ? target : nil
            var result: JSONRecord = ["slides": item.slides.map { slide in
                ["slide_id": slide.id, "label": slide.label, "chart": Chords.chart(slide.chords ?? slide.text, semitones: shift, key: target, nashvilleKey: nashville)]
            }]
            result["chart_key"] = item.chartKey
            result["key"] = target
            return result
        },
        CommandDefinition("transpose_chords", "Move ChordPro chords to another key, or write them as Nashville numbers, without changing anything in the service.",
                          [CommandField("chords", "string", "ChordPro text."), CommandField("from_key", "string", "Key it is written in."),
                           CommandField("to_key", "string", "Key to move to. For Nashville numbers, the song's key."),
                           CommandField("nashville", "boolean", "Write numbers instead of letters.", required: false)],
                          result: CommandField.structure([CommandField("chords", "string", "Rewritten ChordPro.")]), readOnly: true) { _, args in
            guard let shift = Chords.semitones(from: args.string("from_key"), to: args.string("to_key")) else { throw StudioError("Write keys such as G or Bb.") }
            let text = args.string("chords").components(separatedBy: "\n").map {
                Chords.rewrite($0, semitones: args.flag("nashville") ? 0 : shift, key: args.string("to_key"), nashvilleKey: args.flag("nashville") ? args.string("to_key") : nil)
            }.joined(separator: "\n")
            return ["chords": text]
        },
        CommandDefinition("set_slide_builds", "Make objects wait for Next presses before they appear, such as sermon points one at a time. Next shows the next build before moving to the next slide.",
                          [PresentationCommands.slideID, CommandField("builds", "array", "Builds in order. An empty list shows everything at once.", items: SlideBuild.schema)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            let slide = state.session.service.items[location.item].slides[location.slide]
            let objectIDs = Set(slide.objects.map(\.id))
            let builds = try (args.raw["builds"] as? [JSONRecord] ?? []).map { record -> SlideBuild in
                let ids = record["object_ids"] as? [String] ?? []
                guard !ids.isEmpty, ids.allSatisfy(objectIDs.contains) else { throw StudioError("Each build needs objects from this slide.") }
                return SlideBuild(id: record["id"] as? String ?? UUID().uuidString, objectIDs: ids,
                                  animation: (record["animation"] as? String).flatMap(TextAnimation.init(rawValue:)))
            }
            state.session.service.items[location.item].slides[location.slide].builds = builds.isEmpty ? nil : builds
            return ["ok": true]
        },
        CommandDefinition("build_slide_points", "Make each text line of a slide's main text box its own build, revealed one Next press at a time. The lines become separate text boxes stacked in the same place.",
                          [PresentationCommands.slideID, CommandField("object_id", "string", "Text box to split. Defaults to the largest one.", required: false)],
                          result: CommandField.structure([CommandField("builds", "integer", "Number of builds.")]), draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            var slide = state.session.service.items[location.item].slides[location.slide]
            let candidates = slide.objects.filter { $0.elementKind == .text }
            guard let source = args.optionalString("object_id").flatMap({ id in candidates.first { $0.id == id } })
                    ?? candidates.max(by: { $0.text.count < $1.text.count }) else { throw StudioError("This slide has no text to build.") }
            let lines = source.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard lines.count > 1 else { throw StudioError("The text has only one line.") }
            let height = source.boxHeight / Double(lines.count)
            let top = source.y - source.boxHeight / 2
            var pieces: [SlideObject] = []
            for (number, line) in lines.enumerated() {
                var piece = source
                piece.id = source.id + "-point-\(number + 1)"
                piece.text = line
                piece.y = min(1, max(0, top + height * (Double(number) + 0.5)))
                piece.height = max(0.01, height)
                if piece.animation == .none { piece.animation = .rise }
                pieces.append(piece)
            }
            slide.objects.removeAll { $0.id == source.id }
            slide.objects += pieces
            slide.builds = pieces.map { SlideBuild(objectIDs: [$0.id]) }
            state.session.service.items[location.item].slides[location.slide] = slide
            return ["builds": pieces.count]
        },
        CommandDefinition("step_slide_build", "Show the next build of the live slide, or take the last one back, on every following display, without moving to another slide.",
                          [CommandField("direction", "string", "next or previous.", choices: ["next", "previous"])],
                          result: CommandField.structure([CommandField("step", "integer", "Builds now showing."), CommandField("count", "integer", "Builds on the slide.")])) { state, args in
            guard let result = state.session.stepBuild(forward: args.string("direction") == "next") else { throw StudioError("The live slide has no builds left in that direction.") }
            return ["step": result.step, "count": result.count]
        },
        CommandDefinition("format_text", "Format part of a text box's words: bold, italic, underline, strikethrough, a color, a highlight, a size or a font. Choose the words by their position, or by finding them.",
                          [PresentationCommands.objectID, CommandField("start", "integer", "First character, counting from 0.", required: false, min: 0),
                           CommandField("length", "integer", "Number of characters.", required: false, min: 1),
                           CommandField("find", "string", "Format these words instead of a position.", required: false),
                           CommandField("occurrence", "integer", "Which match of find: 1 is the first, 0 formats every match.", required: false, min: 0)] + TextSpan.formatFields,
                          result: CommandField.structure([CommandField("spans", "array", "Formatting on the box.", items: ["type": "object"])]), draftEdit: true) { state, args in
            let location = try state.session.objectLocation(args.string("object_id"))
            var object = state.session.service.items[location.item].slides[location.slide].objects[location.object]
            let text = Array(object.text)
            var ranges: [(Int, Int)] = []
            if let find = args.optionalString("find"), !find.isEmpty {
                let needle = Array(find)
                var found: [(Int, Int)] = []
                var index = 0
                while index + needle.count <= text.count {
                    if Array(text[index..<index + needle.count]) == needle { found.append((index, needle.count)); index += needle.count } else { index += 1 }
                }
                let occurrence = args.integer("occurrence", default: 1)
                ranges = occurrence == 0 ? found : (found.indices.contains(occurrence - 1) ? [found[occurrence - 1]] : [])
                guard !ranges.isEmpty else { throw StudioError("Those words are not in the text box.") }
            } else {
                ranges = [(args.integer("start", default: 0), args.integer("length", default: text.count))]
            }
            var spans = object.spans ?? []
            func change(_ span: inout TextSpan) {
                if let value = args.optionalFlag("bold") { span.bold = value }
                if let value = args.optionalFlag("italic") { span.italic = value }
                if let value = args.optionalFlag("underline") { span.underline = value }
                if let value = args.optionalFlag("strikethrough") { span.strikethrough = value }
                if let value = args.optionalString("color") { span.color = value.isEmpty ? nil : value.uppercased() }
                if let value = args.optionalString("highlight") { span.highlight = value.isEmpty ? nil : value.uppercased() }
                if let value = args.optionalNumber("scale") { span.scale = value == 1 ? nil : value }
                if let value = args.optionalString("font_family") { span.fontFamily = value.isEmpty ? nil : value }
            }
            for (start, length) in ranges {
                var check = TextSpan(start: start, length: length)
                change(&check)
                try check.validate(textLength: text.count)
                spans = TextSpan.applying(spans, start: start, length: length, count: text.count, change: change)
            }
            object.spans = spans.isEmpty ? nil : spans
            state.session.service.items[location.item].slides[location.slide].objects[location.object] = object
            return ["spans": spans.map(\.record)]
        },
        CommandDefinition("clear_text_formatting", "Remove the formatting on part of a text box's words, or on all of them.",
                          [PresentationCommands.objectID, CommandField("start", "integer", "First character.", required: false, min: 0), CommandField("length", "integer", "Characters.", required: false, min: 1)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let location = try state.session.objectLocation(args.string("object_id"))
            var object = state.session.service.items[location.item].slides[location.slide].objects[location.object]
            if let start = args.optionalNumber("start").map(Int.init) {
                let count = object.text.count
                let length = args.integer("length", default: count - start)
                guard start + length <= count else { throw StudioError("The range must be inside the words.") }
                object.spans = TextSpan.applying(object.spans ?? [], start: start, length: length, count: count) { $0 = TextSpan(start: $0.start, length: $0.length) }
                if object.spans?.isEmpty == true { object.spans = nil }
            } else { object.spans = nil }
            state.session.service.items[location.item].slides[location.slide].objects[location.object] = object
            return ["ok": true]
        }
    ]
}

extension StudioSession {
    /// Shows the next or previous build of the live slide on every following display.
    mutating func stepBuild(forward: Bool) -> (step: Int, count: Int)? {
        guard let followers = try? followingOutputIndices() else { return nil }
        var result: (Int, Int)?
        for index in followers {
            guard var cue = outputs[index].live, let builds = cue.slide.builds, !builds.isEmpty else { continue }
            let step = cue.buildStep ?? 0
            let next = forward ? step + 1 : step - 1
            guard (0...builds.count).contains(next) else { continue }
            cue.buildStep = next
            outputs[index].live = cue
            result = (next, builds.count)
        }
        return result
    }

    /// Whether Next should show another build of the live slide instead of moving on.
    var liveSlideHasPendingBuild: Bool {
        guard let followers = try? followingOutputIndices() else { return false }
        return followers.contains { index in
            guard let cue = outputs[index].live, let builds = cue.slide.builds else { return false }
            return (cue.buildStep ?? 0) < builds.count
        }
    }

    var liveSlideHasShownBuild: Bool {
        guard let followers = try? followingOutputIndices() else { return false }
        return followers.contains { (outputs[$0].live?.buildStep ?? 0) > 0 }
    }
}
