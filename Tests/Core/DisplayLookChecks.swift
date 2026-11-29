import Foundation

@main
struct DisplayLookChecks {
    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ScreensLooks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session.json")
        let store = StudioStore(storageURL: url)
        let service = store.service
        let first = "vision-1", second = "vision-2"
        let layers = LiveChannel.allCases.filter { $0 != .media }.map(\.rawValue)
        try store.perform("set_output_look", ["output_id": "stage", "visible_layers": layers, "theme_id": "theme-lower-third"])
        try store.perform("set_output_theme_override", ["output_id": "stage", "kind": "scripture", "mode": "theme", "theme_id": "theme-centered"])
        try store.perform("select_output", ["output_id": "stage"])
        try store.perform("take_service_slide", ["slide_id": first])
        precondition(store.outputs.map { $0.live?.slide.id } == [first, first])
        precondition(store.selectedOutput?.id == "stage")
        precondition(store.outputs[0].isActive(.media) && !store.outputs[1].isActive(.media))
        precondition(store.outputs[0].visibleForeground?.slide.objects != store.outputs[1].visibleForeground?.slide.objects)
        precondition(store.outputs[0].live?.slide.text == store.outputs[1].live?.slide.text)
        precondition(store.service == service)

        try store.perform("show_slide", ["output_id": "stage", "slide_id": "amazing-grace-1"])
        precondition(store.servicePlaybackSlideID == first)
        try store.perform("step_service_playback", ["action": "next_slide"])
        precondition(store.outputs.allSatisfy { $0.live?.slide.id == second })
        try store.perform("set_output_look", ["output_id": "stage", "follows_service": false])
        let held = store.outputs[1]
        try store.perform("step_service_playback", ["action": "previous_slide"])
        try store.perform("play_service_media", ["theme": "ember"])
        precondition(store.outputs[1] == held && store.outputs[0].visibleMedia?.slide.theme == .ember)
        let live = store.outputs
        let preview = try store.lookPreview(outputID: "stage", slideID: first)
        precondition(preview.live?.slide.id == first && !preview.isActive(.media) && store.outputs == live)

        let saved = try store.perform("save_look_preset", ["name": "Worship"])
        guard let preset = saved["preset"] as? JSONRecord, let id = preset["preset_id"] as? String else {
            throw StudioError("The preset command did not return its ID.")
        }
        try store.perform("reset_output_look", ["output_id": "stage"])
        precondition(store.activeLookPresetID == nil && store.outputs[1].isActive(.media))
        precondition(store.outputs[1].live?.slide == service.items.flatMap(\.slides).first { $0.id == second })
        try store.perform("apply_look_preset", ["preset_id": id])
        precondition(store.outputs[1] == held && store.activeLookPresetID == id)
        do {
            _ = try store.perform("set_output_look", ["output_id": "stage", "theme_id": "missing", "follows_service": true])
            preconditionFailure("An invalid alternate theme was accepted.")
        } catch {
            precondition(store.outputs[1] == held && store.activeLookPresetID == id)
        }

        // Every layer can be hidden and revealed independently of the source playback.
        try store.perform("show_output_text", ["output_id": "main", "channel": "message", "text": "Welcome"])
        try store.perform("show_output_text", ["output_id": "main", "channel": "stage", "text": "Stand by"])
        try store.perform("show_output_text", ["output_id": "main", "channel": "overlay", "text": "Logo"])
        try store.perform("show_output_slide_channel", ["output_id": "main", "slide_id": "amazing-grace-1", "channel": "announcement"])
        try store.markPlayingAudio("test-clip", outputID: "main")
        let mainContent = store.outputs[0].channels
        try store.perform("set_output_look", ["output_id": "main", "visible_layers": []])
        precondition(!store.outputs[0].hasContent)
        try store.perform("reset_output_look", ["output_id": "main"])
        precondition(store.outputs[0].channels == mainContent && LiveChannel.allCases.allSatisfy(store.outputs[0].isActive))
        try store.perform("apply_look_preset", ["preset_id": id])

        let reloaded = StudioStore(storageURL: url)
        precondition(reloaded.recoveryMessage == nil && reloaded.activeLookPresetID == id)
        precondition(reloaded.servicePlaybackSlideID == nil && reloaded.outputs.allSatisfy { !$0.hasContent })
        precondition(reloaded.outputs[1].displayLook == held.displayLook)
        try reloaded.perform("show_slide", ["output_id": "stage", "slide_id": "psalm-23-1"])
        let scripture = reloaded.outputs[1].visibleForeground!
        precondition(scripture.slide.objects.first?.fontSize == 84 && scripture.itemKind == .scripture)
        try reloaded.perform("edit_presentation", ["item_id": "psalm-23", "kind": "message"])
        precondition(reloaded.outputs[1].visibleForeground == scripture)
        try reloaded.perform("set_output_theme_override", ["output_id": "stage", "kind": "scripture", "mode": "original"])
        precondition(reloaded.outputs[1].live?.slide.objects == service.items.first { $0.id == "psalm-23" }?.slides[0].objects)
        try reloaded.perform("set_output_theme_override", ["output_id": "stage", "kind": "scripture", "mode": "inherit"])
        precondition(reloaded.outputs[1].visibleForeground?.slide.objects.contains { $0.elementKind == .rectangle } == true)
        try reloaded.perform("copy_output_look", ["source_output_id": "stage", "output_id": "main"])
        precondition(reloaded.outputs[0].displayLook == reloaded.outputs[1].displayLook)
        do {
            _ = try reloaded.perform("take_service_slide", ["slide_id": first])
            preconditionFailure("Sharing a cue without any following outputs should explain how to send directly.")
        } catch {
            precondition(reloaded.outputs[0].live == nil && reloaded.outputs[1].live?.slide.id == "psalm-23-1")
        }
        try checkSharedAnnouncements()
        print("Display Looks, shared and independent playback, announcement themes, preview, masking, presets and reload passed.")
    }

    @MainActor private static func checkSharedAnnouncements() throws {
        let store = StudioStore(storageURL: nil)
        let lobby = try store.perform("add_output", ["name": "Lobby"])["output_id"] as! String
        try store.perform("set_output_look", ["output_id": lobby, "follows_service": false])
        try store.perform("show_output_slide_channel", ["output_id": lobby, "channel": "announcement", "slide_id": "welcome-2"])
        let independent = store.outputs.first { $0.id == lobby }
        try store.perform("set_output_look", ["output_id": "main", "visible_layers": ["announcement"], "theme_id": "theme-centered"])
        try store.perform("set_output_theme_override", ["output_id": "main", "kind": "announcement", "mode": "theme", "theme_id": "theme-lower-third"])
        try store.perform("set_output_look", ["output_id": "stage", "visible_layers": ["slide"]])

        try store.perform("show_service_slide_channel", ["channel": "announcement", "slide_id": "welcome-1"])
        let main = store.outputs.first { $0.id == "main" }!
        let announcement = main.channels?.announcement
        precondition(main.live == nil && announcement?.slide.id == "welcome-1" && announcement?.itemKind == .announcement)
        precondition(announcement?.slide.text == "Welcome home")
        precondition(announcement?.slide.objects.contains { $0.elementKind == .rectangle && $0.themeDecoration == true } == true)
        precondition(store.outputs.first { $0.id == "stage" }?.channels?.announcement == nil)
        precondition(store.outputs.first { $0.id == lobby } == independent)

        // Revealing the previously masked announcement recovers its unmodified slide on this output.
        try store.perform("set_output_look", ["output_id": "stage", "visible_layers": ["announcement"]])
        let stageSlide = store.outputs.first { $0.id == "stage" }?.channels?.announcement?.slide
        precondition(stageSlide != nil && stageSlide == store.service.items.first { $0.id == "welcome" }?.slides.first)
    }
}
