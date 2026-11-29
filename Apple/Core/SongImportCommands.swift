import Foundation

/// Reads plain lyric sheets with a title, section labels and an optional SongSelect footer.
/// Keep the entire source footer in case an export uses a publisher or credit format we do not parse.
enum LyricSheet {
    static func parse(_ raw: String, section: String) throws -> ServiceItem {
        let cleaned = raw.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = cleaned.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.firstIndex(where: { !$0.isEmpty }) else {
            throw StudioError("Add a song title followed by its lyrics.")
        }
        let title = lines[first]
        lines = Array(lines.dropFirst(first + 1))
        let marker = lines.firstIndex { line in
            ["CCLI Song", "CCLI License", "Author:", "Authors:", "Words and Music by", "Copyright", "©", "Publisher:"]
                .contains { line.lowercased().hasPrefix($0.lowercased()) }
        } ?? lines.count
        let footer = Array(lines.dropFirst(marker))
        let footerText = footer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        var slides: [StudioSlide] = []
        var group = "Lyrics"
        var stanza: [String] = []
        func flush() {
            guard !stanza.isEmpty else { return }
            for start in stride(from: 0, to: stanza.count, by: 4) {
                let text = stanza[start..<min(start + 4, stanza.count)].joined(separator: "\n")
                slides.append(StudioSlide(label: group, theme: .ink, objects: [TextObject(text: text)], triggersTheme: false))
            }
            stanza.removeAll(keepingCapacity: true)
        }
        for line in lines.prefix(marker) {
            if line.isEmpty { flush(); continue }
            let label = line.trimmingCharacters(in: CharacterSet(charactersIn: "[]:"))
            if label.range(of: #"^(verse|chorus|pre[- ]?chorus|bridge|refrain|tag|intro|interlude|instrumental|ending|outro)(\s+\d+[a-z]?)?$"#,
                           options: [.caseInsensitive, .regularExpression]) != nil {
                flush()
                group = label
            } else {
                stanza.append(line)
            }
        }
        flush()
        guard !slides.isEmpty else { throw StudioError("The lyric sheet needs at least one line of lyrics below its title.") }
        let songNumber = firstCapture(#"(?im)^CCLI\s+Song\s*(?:#|No\.?|Number)?\s*:?\s*([0-9]+)"#, in: footerText)
        let licenseNumber = firstCapture(#"(?im)^CCLI\s+Licen[cs]e\s*(?:#|No\.?|Number)?\s*:?\s*([0-9]+)"#, in: footerText)
        let writers = firstCapture(#"(?im)^(?:Authors?\s*:|Words and Music by)\s*(.+)$"#, in: footerText)
            ?? footer.enumerated().first(where: { $0.element.localizedCaseInsensitiveContains("CCLI Song") }).flatMap { entry -> String? in
                guard songNumber != nil, entry.offset + 1 < footer.count else { return nil }
                let candidate = footer[entry.offset + 1]
                guard !candidate.isEmpty, candidate.range(of: #"^(©|\(c\)|copyright|ccli|for use|all rights|publisher|\d)"#,
                                                          options: [.caseInsensitive, .regularExpression]) == nil else { return nil }
                return candidate
            }
        let authors = writers?.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
        let legal = footer.filter { $0.hasPrefix("©") || $0.lowercased().hasPrefix("copyright") || $0.lowercased().hasPrefix("publisher:") }
        let credits = SongCredits(authors: authors, copyright: legal.isEmpty ? nil : legal.joined(separator: "\n"),
                                 ccliNumber: songNumber, source: songNumber == nil ? "Lyrics text" : "SongSelect text",
                                 licenseNumber: licenseNumber, sourceFooter: footerText.isEmpty ? nil : footerText)
        return ServiceItem(title: title, section: section, kind: .song, slides: slides, songCredits: credits)
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension PresentationCommands {
    private static let lyricInputs = [
        CommandField("text", "string", "Song title on the first line, then lyrics, optional verse or chorus headings and optional credits."),
        CommandField("section", "string", "Service section for the song. Defaults to Worship.", required: false),
        CommandField("include_credits_slide", "boolean", "Append the supplied credits as an editable slide. Defaults to false.", required: false)
    ]

    private static func songDraft(_ args: CommandValues) throws -> ServiceItem {
        var item = try LyricSheet.parse(args.string("text"), section: args.string("section", default: "Worship"))
        if args.flag("include_credits_slide"), let footer = item.songCredits?.sourceFooter {
            item.slides.append(StudioSlide(label: "Credits", theme: .ink,
                                           objects: [TextObject(text: footer, fontSize: 42)], triggersTheme: false))
        }
        return item
    }

    static let songImportCommands = [
        CommandDefinition("preview_lyrics_text", "Preview the slides and credits for a lyric sheet or SongSelect text export. Pass the same inputs to import_lyrics_text to add it. Preview IDs are temporary.", lyricInputs,
                          result: wrap("item", itemSchema), readOnly: true) { _, args in
            ["item": try StudioJSON.dictionary(songDraft(args))]
        },
        CommandDefinition("import_lyrics_text", "Add a song to the service draft using plain text, including SongSelect lyric exports. Keep its original credit footer, section labels and CCLI identifiers. Current live cues stay on air.", lyricInputs,
                          result: draftResult, draftEdit: true) { state, args in
            let item = try songDraft(args)
            let insertion = state.session.service.items.lastIndex(where: { $0.section == item.section }).map { $0 + 1 }
                ?? state.session.service.items.endIndex
            state.session.service.items.insert(item, at: insertion)
            state.session.selectedItemID = item.id
            state.session.selectedSlideID = item.slides.first?.id
            return selectedResult(state.session)
        }
    ]
}
