import SwiftUI

/// Theme objects selected together in the theme editor with Shift-click or a drag across the canvas.
/// They move together and line up with Edit › Arrange › Align Objects, as several slide objects do.
@MainActor
final class ThemeSelection: ObservableObject {
    static let shared = ThemeSelection()
    @Published private(set) var themeID: String?
    @Published private(set) var elementIDs: Set<String> = []

    /// The selection on a layout, dropping objects that are no longer on it.
    func elements(in theme: PresentationTheme?) -> Set<String> {
        guard let theme, theme.id == themeID else { return [] }
        return elementIDs.intersection(theme.elements.map(\.id))
    }

    func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("theme_id", "string", "Layout currently selected in the theme editor.", required: false),
            CommandField("primary_element_id", "string", "Object shown in the inspector.", required: false),
            CommandField("element_ids", "array", "Objects selected together on that layout.", items: ["type": "string"])
        ])
        let report = { [self, weak store] () -> JSONRecord in
            let theme = store?.selectedPresentationTheme
            var result: JSONRecord = ["element_ids": elements(in: theme).sorted()]
            result["theme_id"] = theme?.id
            result["primary_element_id"] = store?.selectedThemeElement?.id
            return result
        }
        store.registerNativeTool(name: "get_theme_editor_selection", description: "Read the objects selected together in the theme editor.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in report() }
        store.registerNativeTool(name: "set_theme_editor_selection", description: "Select several objects together on a theme layout, like Shift-clicking them or dragging across the canvas. An empty list clears both the multi-selection and the inspector unless primary_element_id is supplied. Use primary_element_id to choose what the inspector shows. Line them up with arrange_theme_elements and move them together with drag_editor_object and object_ids.",
                                 inputs: CommandField.structure([
                                    CommandField("theme_id", "string", "Layout ID from list_presentation_themes."),
                                    CommandField("element_ids", "array", "Objects on that layout.", items: ["type": "string"]),
                                    CommandField("primary_element_id", "string", "Object to inspect. Defaults to a selected object, or clears the inspector when no objects are selected.", required: false)
                                 ]), outputSchema: state) { [self, weak store] args in
            guard let store, let id = args["theme_id"] as? String, let theme = store.presentationThemes.first(where: { $0.id == id }) else {
                throw StudioError("Choose a theme layout.")
            }
            let ids = Set(args["element_ids"] as? [String] ?? [])
            guard ids.isSubset(of: Set(theme.elements.map(\.id))) else { throw StudioError("Choose objects on this layout.") }
            let previous = store.selectedPresentationTheme?.id == id ? store.selectedThemeElement?.id : nil
            let primary = args["primary_element_id"] as? String
                ?? previous.flatMap { ids.contains($0) ? $0 : nil }
                ?? theme.elements.first(where: { ids.contains($0.id) })?.id ?? ""
            try store.perform("select_presentation_theme", ["theme_id": id, "element_id": primary])
            themeID = id
            elementIDs = ids
            return report()
        }
    }
}
