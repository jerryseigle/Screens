import SwiftUI

@MainActor
final class MediaBrowserState: ObservableObject {
    static let shared = MediaBrowserState()
    @Published private(set) var query = ""

    func entries(in store: StudioStore) -> [MediaLibraryItem] {
        MediaLibraryItem.items(in: store.service).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    func nextSlide(in store: StudioStore) -> StudioSlide? {
        guard let item = store.selectedItem, let selected = store.selectedSlide,
              let position = item.slides.firstIndex(where: { $0.id == selected.id }) else { return nil }
        return item.slides.dropFirst(position + 1).first
    }

    func register(in store: StudioStore, playback settings: PlaybackButtonSettings? = nil) {
        let playback = settings ?? .shared
        let search = CommandField("query", "string", "Case-insensitive part of the name. Use an empty string to show every entry.")
        let entry = CommandField.structure([
            CommandField("id", "string", "Stable browser entry identifier."),
            CommandField("name", "string", "Name shown in the browser."),
            CommandField("media_id", "string", "For imported files, pass this ID to show_media or place_media.", required: false),
            CommandField("can_edit_transition", "boolean", "A media transition override is available for this imported asset."),
            CommandField("can_remove", "boolean", "Remove from Library is available. Use request_operator_removal with kind media and this media_id."),
            PresentationCommands.theme()
        ])
        let target = CommandField("target_output_ids", "array", "Displays that will receive media when a browser entry is played.", items: ["type": "string"])
        let output = CommandField.structure([search, target,
                                            CommandField("attach_slide_id", "string", "Current destination for Attach to selected slide.", required: false),
                                            CommandField("append_item_id", "string", "Presentation targeted by Create slide from media.", required: false),
                                            CommandField("insert_before_slide_id", "string", "Destination for inserting after the selection, when a following slide exists.", required: false), CommandField("visible", "boolean", "Whether the operator has opened the media shelf."),
                                            CommandField("entries", "array", "Matching imported files and built-in themes. Pass the supplied media_id or theme to show_media.", items: entry),
                                            CommandField("playing_id", "string", "Browser entry currently playing on the selected display.", required: false)])
        let state = { [weak store] () throws -> JSONRecord in
            guard let store else { throw StudioError("Open Screens to see the media browser.") }
            var result: JSONRecord = ["query": self.query, "target_output_ids": playback.scope.destination(in: store).outputIDs, "visible": DeskNavigation.shared.mediaOpen,
                                      "entries": self.entries(in: store).map { entry in
                                          var fields = entry.commandFields
                                          fields["id"] = entry.id
                                          fields["name"] = entry.name
                                          fields["can_edit_transition"] = fields["media_id"] != nil
                                          fields["can_remove"] = fields["media_id"] != nil
                                          return fields
                                      }]
            result["attach_slide_id"] = store.selectedSlide?.id
            result["append_item_id"] = store.selectedItem?.id
            result["insert_before_slide_id"] = self.nextSlide(in: store)?.id
            result["playing_id"] = MediaLibraryItem.playingID(on: store.selectedOutput)
            return result
        }
        store.registerNativeTool(name: "play_browser_media", description: "Play a Media shelf entry on the operator's current playback destination, exactly as clicking its thumbnail. Use get_media_browser for the entry ID and affected displays.",
                                 inputs: CommandField.structure([CommandField("entry_id", "string", "ID from get_media_browser.")]),
                                 outputSchema: CommandField.structure([target])) { [weak store] args in
            guard let store, let entry = MediaLibraryItem.items(in: store.service).first(where: { $0.id == args["entry_id"] as? String }) else {
                throw StudioError("Choose an entry from the Media browser.")
            }
            let ids = playback.scope.destination(in: store).outputIDs
            switch playback.scope {
            case .service: try store.perform("play_service_media", entry.commandFields)
            case .selectedOutput:
                guard let id = ids.first else { throw StudioError("Select a display for media playback.") }
                try store.perform("show_media", entry.playbackFields(on: id))
            }
            return ["target_output_ids": ids]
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
