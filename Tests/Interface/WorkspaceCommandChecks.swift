import Foundation
@testable import Screens

/// Run against the macOS debug module. Uses an in-memory service and a private broadcast preset.
@main
struct WorkspaceCommandChecks {
    @MainActor static func main() throws {
        let store = StudioStore(storageURL: nil)
        DeskNavigation.shared.register(in: store)
        let suite = "screens-workspace-fixture-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        PlaybackButtonSettings(defaults: defaults).register(in: store)
        let transitionSettings = TransitionSettings(defaults: defaults)
        transitionSettings.register(in: store)
        TransitionWorkspace(settings: transitionSettings).register(in: store)
        let broadcast = BroadcastCoordinator(defaults: defaults)
        broadcast.register(in: store)
        let catalog = Dictionary(uniqueKeysWithValues: store.tools.map { ($0["name"] as! String, $0) })
        @discardableResult
        func checked(_ name: String, _ args: JSONRecord = [:]) throws -> JSONRecord {
            let schema = catalog[name]!["outputSchema"] as! JSONRecord
            let result = try store.perform(name, args)
            try CommandValidation.validate(result, schema: schema, key: name)
            return result
        }
        func expectError(_ name: String, _ args: JSONRecord) {
            do { try checked(name, args); fatalError("Expected rejection from " + name) } catch {}
        }

        let beforeClock = OperatorClock.text(at: .now)
        let clock = try checked("get_workspace_view")["clock"] as? String
        precondition(clock == beforeClock || clock == OperatorClock.text(at: .now))

        try checked("open_service_form", ["form": "new_service"])
        try checked("set_operator_form_draft", ["location": "sidebar", "title": "Fixture"])
        let form = try checked("get_operator_form_draft", ["location": "sidebar"])
        precondition(form["title"] as? String == "Fixture" && store.service.title != "Fixture")
        try checked("set_service_sidebar", ["tab": "library", "scope": "presentations", "query": "Grace"])
        expectError("get_operator_form_draft", ["location": "sidebar"])
        let rows = try checked("get_service_browser")["rows"] as! [JSONRecord]
        precondition(!rows.isEmpty && rows.allSatisfy { ($0["title"] as? String)?.localizedCaseInsensitiveContains("Grace") == true })
        try checked("set_workspace_panel", ["panel": "displays"])
        precondition(DeskNavigation.shared.page == .displays)
        try checked("open_workspace_form", ["form": "rename_output", "output_id": "main"])
        try checked("set_operator_form_draft", ["location": "workspace", "name": "Fixture display"])
        try checked("submit_operator_form", ["location": "workspace"])
        precondition(store.outputs.first(where: { $0.id == "main" })?.name == "Fixture display")
        let initialTarget = store.selectedOutput?.id
        let lookView = try checked("open_workspace_view", ["view": "looks", "look_output_id": "stage"])
        precondition(lookView["look_output_id"] as? String == "stage" && store.selectedOutput?.id == initialTarget)
        let expanded = try checked("set_look_theme_overrides_expanded", ["output_id": "stage", "expanded": true])
        precondition(expanded["expanded_look_theme_outputs"] as? [String] == ["stage"])
        try checked("set_look_theme_overrides_expanded", ["output_id": "stage", "expanded": false])
        try checked("show_slide", ["output_id": "stage", "slide_id": store.selectedSlide!.id])
        let beforeBrowsing = store.outputs
        let chooserOverview = try checked("open_display_theme_chooser", ["output_id": "stage"])
        precondition(chooserOverview["gallery_id"] == nil)
        let starterGallery = store.presentationThemes.first { $0.id == "theme-lower-third" }!.resolvedGalleryID
        let openedGallery = try checked("browse_display_theme_gallery", ["output_id": "stage", "gallery_id": starterGallery])
        precondition(openedGallery["gallery_id"] as? String == starterGallery && openedGallery["theme_id"] == nil)
        expectError("browse_display_theme_gallery", ["output_id": "stage", "gallery_id": "missing-gallery"])
        expectError("browse_display_theme_gallery", ["output_id": "main", "gallery_id": starterGallery])
        let highlighted = try checked("preview_display_theme_choice", ["output_id": "stage", "theme_id": "theme-lower-third"])
        precondition(highlighted["theme_id"] as? String == "theme-lower-third" && highlighted["gallery_id"] as? String == starterGallery)
        let returned = try checked("browse_display_theme_gallery", ["output_id": "stage"])
        precondition(returned["gallery_id"] == nil && returned["theme_id"] as? String == "theme-lower-third" && store.outputs == beforeBrowsing)
        expectError("apply_display_theme_choice", ["output_id": "main"])
        try checked("close_display_theme_chooser", ["output_id": "stage"])
        precondition(store.outputs == beforeBrowsing)
        try checked("open_display_theme_chooser", ["output_id": "stage"])
        try checked("preview_display_theme_choice", ["output_id": "stage", "theme_id": "theme-lower-third"])
        let appliedChoice = try checked("apply_display_theme_choice", ["output_id": "stage"])
        precondition(appliedChoice["open"] as? Bool == false)
        precondition(store.outputs.first { $0.id == "stage" }?.displayLook.themeID == "theme-lower-third")
        precondition(store.outputs.first { $0.id == "main" }?.displayLook.themeID == nil)
        try checked("open_display_theme_chooser", ["output_id": "stage"])
        try checked("preview_display_theme_choice", ["output_id": "stage"])
        try checked("apply_display_theme_choice", ["output_id": "stage"])
        precondition(store.outputs == beforeBrowsing)
        expectError("open_workspace_view", ["view": "looks", "look_output_id": "missing"])
        try checked("open_workspace_form", ["form": "save_look_preset"])
        try checked("set_operator_form_draft", ["location": "workspace", "name": "Sunday morning"])
        try checked("submit_operator_form", ["location": "workspace"])
        let lookID = store.lookPresets.first { $0.name == "Sunday morning" }!.id
        try checked("open_workspace_form", ["form": "rename_look_preset", "preset_id": lookID])
        let lookForm = try checked("get_operator_form_draft", ["location": "workspace"])
        precondition(lookForm["preset_id"] as? String == lookID)
        try checked("set_operator_form_draft", ["location": "workspace", "name": "Morning worship"])
        try checked("submit_operator_form", ["location": "workspace"])
        precondition(store.lookPresets.first { $0.id == lookID }?.name == "Morning worship")
        precondition(DeskNavigation.shared.destination == .looks)
        let item = store.service.items.first!
        try checked("request_operator_removal", ["kind": "presentation", "target_id": item.id])
        expectError("resolve_operator_removal", ["target_id": "wrong", "confirm": true])
        try checked("resolve_operator_removal", ["target_id": item.id, "confirm": false])
        precondition(store.service.items.contains { $0.id == item.id })

        try checked("open_live_controls", ["channel": "message", "output_id": "main"])
        try checked("set_live_draft", ["text": "Fixture announcement"])
        let draft = try checked("get_live_draft")
        precondition(draft["ready"] as? Bool == true && store.selectedOutput?.hasContent == false)
        expectError("send_live_draft", ["output_id": "stage"])
        try checked("send_live_draft", ["output_id": "main"])
        precondition(store.selectedOutput?.isActive(.message) == true)
        try checked("open_live_controls", ["channel": "audio"])
        try checked("set_live_audio_picker", ["open": true])
        try checked("set_live_audio_picker", ["open": false])
        try checked("set_live_draft", ["volume": 0.4])
        expectError("set_live_draft", ["text": "Not an audio field"])

        try checked("open_transition_controls", ["scope": "presentation", "target_id": item.id, "channel": "slide"])
        try checked("set_transition_override", ["scope": "presentation", "target_id": item.id, "channel": "slide", "kind": "wipe", "duration": 0.75])
        try checked("edit_transition_duration_field", ["action": "edit", "text": "1.25"])
        try checked("edit_transition_duration_field", ["action": "commit"])
        let transition = try checked("get_transition_override", ["scope": "presentation", "target_id": item.id, "channel": "slide"])
        precondition((transition["override"] as? JSONRecord)?["duration"] as? Double == 1.25)
        try checked("set_transition_browser", ["filter": "all", "query": "wipe", "panel": "gallery"])
        let matches = try checked("list_visible_transition_effects")["effects"] as! [JSONRecord]
        precondition(!matches.isEmpty && matches.allSatisfy { ($0["title"] as? String)?.localizedCaseInsensitiveContains("wipe") == true })
        try checked("set_transition_favorite", ["kind": "wipe", "duration": 1.25, "favorite": true])
        try checked("edit_transition_favorite_name", ["action": "open"])
        try checked("edit_transition_favorite_name", ["action": "edit", "name": "Fixture wipe"])
        let naming = try checked("get_transition_view")
        precondition(naming["favorite_name"] as? String == "Fixture wipe")
        try checked("edit_transition_favorite_name", ["action": "save"])
        precondition(transitionSettings.savedFavorites.first?.name == "Fixture wipe")
        let preview = try checked("preview_transition", ["progress": 0.65])
        precondition(preview["progress"] as? Double == 0.65 && preview["playing"] as? Bool == false)
        try checked("close_transition_controls")

        try checked("set_broadcast_draft", ["fps": 24, "server": "still typing", "stream_key": "fixture-secret"])
        let before = try checked("get_broadcast_settings")
        let staged = try checked("get_broadcast_draft")
        precondition(before["fps"] as? Int == 30 && staged["fps"] as? Int == 24)
        precondition(staged["has_stream_key"] as? Bool == true && staged["stream_key"] == nil)
        expectError("save_broadcast_draft", [:])
        precondition(broadcast.settings.server == "" && broadcast.key == "")
        try checked("set_broadcast_draft", ["server": "rtmps://example.invalid/live"])
        try checked("save_broadcast_draft")
        precondition(broadcast.settings.fps == 24 && broadcast.key == "fixture-secret" && !broadcast.busy)
        expectError("set_recording_share_picker", ["open": true])

        func expectDestination(_ result: JSONRecord, _ scope: String, _ label: String, _ outputIDs: [String]) {
            precondition(result["scope"] as? String == scope)
            precondition(result["label"] as? String == label)
            precondition(result["output_ids"] as? [String] == outputIDs)
        }
        expectDestination(try checked("get_playback_scope"), "service", "All Displays", ["main", "stage"])
        try checked("set_output_look", ["output_id": "stage", "follows_service": false])
        let balconyID = try checked("add_output", ["name": "Balcony"])["output_id"] as! String
        let followers = ["main", balconyID]
        expectDestination(try checked("get_playback_scope"), "service", "Following Displays (2 of 3)", followers)
        let recipients = try checked("take_service_slide", ["slide_id": "vision-1"])["output_ids"] as? [String]
        precondition(recipients == followers)
        try checked("remove_output", ["output_id": balconyID])
        expectDestination(try checked("get_playback_scope"), "service", "Following Displays (1 of 2)", ["main"])
        try checked("set_output_look", ["output_id": "main", "follows_service": false])
        expectDestination(try checked("get_playback_scope"), "service", "No Following Displays", [])
        expectError("press_playback_button", [:])

        try checked("select_output", ["output_id": "stage"])
        expectDestination(try checked("set_playback_scope", ["scope": "selected_output"]), "selected_output", "Stage Display", ["stage"])
        try checked("rename_output", ["output_id": "stage", "name": "Choir Monitor"])
        expectDestination(try checked("get_playback_scope"), "selected_output", "Choir Monitor", ["stage"])
        try checked("show_slide", ["output_id": "stage", "slide_id": "vision-1"])
        try checked("press_playback_button")
        precondition(store.selectedOutput?.live?.slide.id == "vision-2" && store.servicePlaybackSlideID == "vision-1")
        expectDestination(try checked("set_playback_scope", ["scope": "service"]), "service", "No Following Displays", [])
        print("Operator form, removal, panel, live draft, transition, broadcast, picker and playback destination checks passed.")
    }
}
