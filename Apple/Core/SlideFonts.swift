import CoreText
import Foundation

/// Family names are portable. A slide retains its choice while a second device uses its built-in fallback.
enum SlideFonts {
    static let families = (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? [])
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    private static let available = Set(families)
    static func matching(_ query: String) -> [String] {
        families.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }
    static func resolves(_ name: String) -> Bool { available.contains(name) }
}

extension PresentationCommands {
    static let listFonts = CommandDefinition("list_font_families", "List typeface families installed on this device for the slide editor. Use a returned family with edit_slide_object.", [
        CommandField("query", "string", "Optional part of a font family name.", required: false)
    ], result: CommandField.structure([
        CommandField("families", "array", "Available font family names.", items: ["type": "string"])
    ]), readOnly: true) { _, args in
        let query = args.string("query")
        return ["families": SlideFonts.matching(query)]
    }
}
