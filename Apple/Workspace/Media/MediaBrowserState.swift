import SwiftUI

@MainActor
final class MediaBrowserState: ObservableObject {
    static let shared = MediaBrowserState()
    @Published private(set) var query = ""

    func entries(in store: StudioStore) -> [MediaLibraryItem] {
        MediaLibraryItem.items(in: store.service).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    func register(in store: StudioStore) {
        let search = CommandField("query", "string", "Case-insensitive part of the name. Use an empty string to show every entry.")
        let entry = CommandField.structure([
            CommandField("id", "string", "Stable browser entry identifier."),
            CommandField("name", "string", "Name shown in the browser."),
            CommandField("media_id", "string", "For imported files, pass this ID to show_media or place_media.", required: false),
            PresentationCommands.theme()
        ])
        let output = CommandField.structure([search, CommandField("visible", "boolean", "Whether the operator has opened the media shelf."),
                                            CommandField("entries", "array", "Matching imported files and built-in themes. Pass the supplied media_id or theme to show_media.", items: entry),
                                            CommandField("playing_id", "string", "Browser entry currently playing on the selected display.", required: false)])
        weak var session = store
        func state() throws -> JSONRecord {
            guard let store = session else { throw StudioError("Open Screens to see the media browser.") }
            var result: JSONRecord = ["query": self.query, "visible": DeskNavigation.shared.mediaOpen,
                                      "entries": self.entries(in: store).map { entry in
                                          var fields = entry.commandFields
                                          fields["id"] = entry.id
                                          fields["name"] = entry.name
                                          return fields
                                      }]
            result["playing_id"] = MediaLibraryItem.playingID(on: store.selectedOutput)
            return result
        }
        store.registerNativeTool(name: "get_media_browser", description: "Read the operator's media search, matching files and built-in designs, and the playing entry.",
                                 inputs: CommandField.structure([]), outputSchema: output, readOnly: true) { _ in try state() }
        store.registerNativeTool(name: "set_media_browser_search", description: "Set or clear the Media shelf's name filter. Use show_media_browser to open the shelf.",
                                 inputs: CommandField.structure([search]), outputSchema: output) { args in
            self.query = args["query"] as? String ?? ""
            return try state()
        }
    }
}
