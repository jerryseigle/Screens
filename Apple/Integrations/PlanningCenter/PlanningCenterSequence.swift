import Foundation

/// A Planning Center song order turned into a Screens arrangement. Planning Center writes sections the way a band
/// does, in full or short ("Verse 1", "V1", "C", "PC", "Chorus x2"), and a song's own sections may be named a little
/// differently ("Chorus" for "Chorus 1"), so each label is matched by meaning rather than by exact spelling. Labels
/// that match no section are reported instead of being dropped without a word.
enum PlanningCenterSequence {
    /// Short forms bands use for section names.
    private static let shortForms: [String: String] = [
        "v": "verse", "vs": "verse", "c": "chorus", "ch": "chorus", "cho": "chorus", "pc": "prechorus", "pre": "prechorus",
        "b": "bridge", "br": "bridge", "t": "tag", "i": "intro", "in": "intro", "o": "outro", "out": "outro",
        "e": "ending", "end": "ending", "inst": "instrumental", "int": "interlude", "r": "refrain", "ref": "refrain",
        "tu": "turnaround", "ta": "turnaround", "vamp": "vamp", "post": "postchorus", "postchorus": "postchorus"
    ]

    /// The order the plan plays a song in: the order changed for this plan when there is one, which wins, or else the
    /// arrangement's saved order. Each list is read in full form first, then short form.
    static func labels(item: JSONRecord, arrangement: JSONRecord) -> (labels: [String], customized: Bool) {
        func list(_ record: JSONRecord, _ keys: [String]) -> [String] {
            for key in keys {
                let values = (record[key] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !values.isEmpty { return values }
            }
            return []
        }
        let custom = list(item, ["custom_arrangement_sequence", "custom_arrangement_sequence_full", "custom_arrangement_sequence_short"])
        if !custom.isEmpty { return (custom, true) }
        return (list(arrangement, ["sequence", "sequence_full", "sequence_short"]), false)
    }

    /// Section positions in play order for the labels, with repeats ("Chorus x2") written out, and the labels that
    /// match no section.
    static func order(_ labels: [String], sections: [String]) -> (order: [Int], unmatched: [String]) {
        var order: [Int] = [], unmatched: [String] = []
        for label in labels {
            let (name, times) = repeats(label)
            if let index = match(name, sections: sections) {
                order += Array(repeating: index, count: times)
            } else if !unmatched.contains(label) {
                unmatched.append(label)
            }
        }
        return (order, unmatched)
    }

    /// The section a label means: the same name, then the same kind and number, where a section with no number
    /// stands for number 1 ("Chorus 1" plays "Chorus", "Verse" plays "Verse 1").
    static func match(_ label: String, sections: [String]) -> Int? {
        if let exact = sections.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).localizedCaseInsensitiveCompare(label) == .orderedSame }) {
            return exact
        }
        let wanted = parts(label)
        guard !wanted.kind.isEmpty else { return nil }
        let candidates = sections.indices.filter { parts(sections[$0]).kind == wanted.kind }
        if let same = candidates.first(where: { parts(sections[$0]).number == wanted.number }) { return same }
        if (wanted.number ?? 1) == 1 {
            return candidates.first { (parts(sections[$0]).number ?? 1) == 1 }
        }
        return nil
    }

    /// The kind of section in plain letters ("verse", "prechorus") and its number, from a full or short name.
    static func parts(_ name: String) -> (kind: String, number: Int?) {
        let trimmed = name.trimmingCharacters(in: .whitespaces).lowercased()
        let letters = String(trimmed.prefix { !$0.isNumber }).filter(\.isLetter)
        let digits = String(trimmed.drop { !$0.isNumber }.prefix { $0.isNumber })
        return (shortForms[letters] ?? letters, Int(digits))
    }

    /// A label's name and how many times it plays: "Chorus x2", "Chorus 2x" and "Chorus (x2)" play twice. A plain
    /// "Chorus 2" is the second chorus, not a repeat.
    static func repeats(_ label: String) -> (name: String, times: Int) {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        let pattern = #"\s*\(?\s*(?:[xX×]\s*(\d+)|(\d+)\s*[xX×])\s*\)?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) else { return (trimmed, 1) }
        let count = [1, 2].lazy.compactMap { Range(found.range(at: $0), in: trimmed).flatMap { Int(trimmed[$0]) } }.first ?? 1
        let name = String(trimmed[..<(Range(found.range, in: trimmed)?.lowerBound ?? trimmed.endIndex)])
        return (name.isEmpty ? trimmed : name, min(max(count, 1), 8))
    }
}

extension ServiceItem {
    /// Makes the plan's song order an arrangement of this song and chooses it, replacing an arrangement of the same
    /// name so filling again keeps one copy. Returns the labels that match no section, and whether it was applied.
    mutating func applyPlanningSequence(_ labels: [String], name: String) -> (applied: Bool, unmatched: [String]) {
        let songSections = sections ?? []
        let (order, unmatched) = PlanningCenterSequence.order(labels, sections: songSections.map(\.name))
        guard !order.isEmpty else { return (false, unmatched) }
        var list = arrangements ?? []
        let sectionIDs = order.map { songSections[$0].id }
        if let existing = list.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            list[existing].sectionIDs = sectionIDs
            arrangementID = list[existing].id
        } else {
            let arrangement = SongArrangement(name: name, sectionIDs: sectionIDs)
            list.append(arrangement)
            arrangementID = arrangement.id
        }
        arrangements = list
        return (true, unmatched)
    }
}
