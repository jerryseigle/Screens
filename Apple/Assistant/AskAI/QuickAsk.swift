import Foundation

/// Requests Screens understands by itself, so they run at once without any AI: "next", "chorus", "clear the slide",
/// "John 3:16". Only a whole request counts; anything more goes to the AI.
enum QuickAsk {
    struct Step { let command: String; let input: JSONRecord; let done: String }

    private static let polite: Set<String> = ["please", "now", "the", "a", "screens", "hey", "ok", "okay", "can", "you", "could", "just", "slide", "slides"]

    static func step(for text: String, sections: [String], books: [SpokenReference.Book]) -> Step? {
        let said = HeardWords.split(text)
        guard !said.isEmpty, said.count <= 14 else { return nil }
        let words = said.filter { !polite.contains($0) }, line = words.joined(separator: " ")
        if said.count <= 5 {
            switch line {
            case "next", "go next", "forward", "advance": return Step(command: "step_service_playback", input: ["action": "next_slide"], done: "Next slide")
            case "previous", "back", "go back", "last": return Step(command: "step_service_playback", input: ["action": "previous_slide"], done: "Previous slide")
            case "undo", "undo that", "take that back": return Step(command: "undo", input: [:], done: "Undid the last edit")
            case "clear to logo", "logo", "show logo", "show our logo": return Step(command: "clear_to_logo", input: [:], done: "Cleared to the logo")
            case "clear all", "clear everything": return Step(command: "clear_service_layers", input: ["channels": LiveChannel.allCases.map(\.rawValue)], done: "Cleared every layer")
            case "clear", "clear words", "clear lyrics", "clear text": if line != "clear" || said.contains(where: { $0.hasPrefix("slide") }) {
                return Step(command: "clear_service_layers", input: ["channels": ["slide"]], done: "Cleared the slide")
            }
            case "clear media", "clear background": return Step(command: "clear_service_layers", input: ["channels": ["media"]], done: "Cleared the media")
            case "clear messages", "clear message": return Step(command: "clear_service_layers", input: ["channels": ["message"]], done: "Cleared the messages")
            case "clear overlays", "clear overlay": return Step(command: "clear_service_layers", input: ["channels": ["overlay"]], done: "Cleared the overlays")
            default: break
            }
        }
        let verbs: Set<String> = ["go", "to", "show", "take", "me", "us", "open", "put", "up", "on", "screen", "pull", "bring", "read", "display", "turn", "in", "bible"]
        // "Go to the chorus", when this song has one.
        let target = words.filter { !verbs.contains($0) }.joined(separator: " ")
        if words.count <= 7, let section = sections.first(where: { HeardWords.split($0).joined(separator: " ") == target }) {
            return Step(command: "go_to_section", input: ["section": section], done: "Went to \(section)")
        }
        // "Put up John 3:16", and nothing else.
        let found = SpokenReference.all(in: said, books: books)
        if found.count == 1, let reference = found.first, !reference.isOpen,
           said.enumerated().allSatisfy({ reference.words.contains($0.offset) || polite.contains($0.element) || verbs.contains($0.element) }) {
            return Step(command: "show_scripture", input: ["reference": reference.text], done: "Showed \(reference.text)")
        }
        return nil
    }
}

/// Picks the commands a request probably needs, because sending all of them every time would be slow.
struct CommandFinder {
    private struct Row { let name: String; let nameWords: Set<String>; let words: Set<String>; let tool: JSONRecord }
    private let rows: [Row]
    private let rarity: [String: Double]
    /// Used so often in a service that the model always knows them.
    private static let always = ["take_service_slide", "step_service_playback", "show_scripture", "go_to_section", "clear_service_layers"]
    private static let alike: [String: [String]] = ["song": ["presentation", "lyrics"], "picture": ["image"], "photo": ["image"], "background": ["media"], "video": ["media", "video"], "verse": ["scripture", "section"], "bible": ["scripture"],
                                                    "camera": ["video", "input"], "display": ["output"], "screen": ["output", "display"], "countdown": ["timer"], "font": ["text", "format"], "color": ["format", "style"], "look": ["look", "preset"],
                                                    "stream": ["stream", "live"], "record": ["recording"], "logo": ["logo"], "lower": ["lower", "third"], "announcement": ["announcement", "presentation"], "service": ["service"], "theme": ["theme"]]

    init(_ tools: [JSONRecord]) {
        rows = tools.compactMap { tool in
            guard let name = tool["name"] as? String, !AskAI.kept.contains(name) else { return nil }
            let named = Set(Self.words(name.replacingOccurrences(of: "_", with: " ")))
            return Row(name: name, nameWords: named, words: named.union(Self.words(tool["description"] as? String ?? "")), tool: tool)
        }
        var seen: [String: Double] = [:]
        for row in rows { for word in row.words { seen[word, default: 0] += 1 } }
        let count = Double(rows.count)
        rarity = seen.mapValues { log(count / $0) }
    }

    private static func words(_ text: String) -> [String] {
        HeardWords.split(text).filter { $0.count > 2 }.map { word in word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word }
    }

    func find(_ request: String, limit: Int, withUsual: Bool = false) -> [JSONRecord] {
        var wanted: [String: Double] = [:]
        for word in Self.words(request) {
            wanted[word] = 1
            for other in Self.alike[word] ?? [] where wanted[other] == nil { wanted[other] = 0.7 }
        }
        let scored = rows.map { row in
            (row, wanted.reduce(0) { sum, word in
                let weight = (rarity[word.key] ?? 0) * word.value
                return sum + (row.nameWords.contains(word.key) ? weight * 3 : row.words.contains(word.key) ? weight : 0)
            } / (1 + Double(row.nameWords.count) * 0.12))
        }
        var chosen = scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
        if withUsual { chosen += rows.filter { row in Self.always.contains(row.name) && !chosen.contains { $0.name == row.name } } }
        return chosen.map(\.tool)
    }

    /// A command as the model reads it: what it does and what it takes.
    static func brief(_ tool: JSONRecord, longest: Int = 500) -> String {
        let inputs = (tool["inputSchema"] as? JSONRecord)?["properties"] as? JSONRecord ?? [:]
        let needed = (tool["inputSchema"] as? JSONRecord)?["required"] as? [String] ?? []
        let schema: JSONRecord = ["inputs": inputs, "required": needed]
        let text = (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "- \(tool["name"] as? String ?? ""): \((tool["description"] as? String ?? "").prefix(longest)) \(text)"
    }
}
