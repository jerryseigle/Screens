import Foundation
@testable import Screens

/// Run against the macOS debug module. Every action uses a discoverable command.
@main
struct AnnouncementChecks {
    @MainActor static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ScreensAnnouncements-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("session.json")
        let store = StudioStore(storageURL: file)
        DeskNavigation.shared.register(in: store)
        let catalog = Dictionary(uniqueKeysWithValues: store.tools.map { ($0["name"] as! String, $0) })
        @discardableResult
        func run(_ name: String, _ args: JSONRecord = [:]) throws -> JSONRecord {
            let result = try store.perform(name, args)
            try CommandValidation.validate(result, schema: catalog[name]!["outputSchema"] as! JSONRecord, key: name)
            return result
        }
        func likelySlides() throws -> [String] {
            try run("get_live_draft")["available_slide_ids"] as! [String]
        }
        let song = "vision", first = "vision-1", second = "vision-2"
        try run("take_service_slide", ["slide_id": "amazing-grace-1"])
        let underlying = store.outputs[0]
        try run("open_live_controls", ["channel": "announcement", "output_id": "main"])
        let initial = try likelySlides()
        precondition(initial.contains("welcome-1") && !initial.contains(first))
        try run("edit_presentation", ["item_id": song, "announcement_mode": "include"])
        try run("edit_slide", ["slide_id": second, "announcement_mode": "exclude"])
        let marked = try likelySlides()
        precondition(marked.contains(first) && !marked.contains(second) && store.outputs[0] == underlying)
        let draftSong = store.service.items.first { $0.id == song }!
        precondition(draftSong.kind == .song && draftSong.playsAsAnnouncement(draftSong.slides[0]))
        try run("undo")
        let undone = try likelySlides()
        precondition(undone.contains(second))
        try run("redo")
        let restored = StudioStore(storageURL: file)
        precondition(restored.service.items.first { $0.id == song } == draftSong)
        try run("get_service")

        try run("take_service_slide", ["slide_id": first])
        let cue = store.outputs[0].channels!.announcement!
        precondition(cue.slide.id == first && cue.itemKind == .song && cue.followsServiceTiming == true)
        precondition(store.outputs[1].channels?.announcement?.takeID == cue.takeID)
        precondition(store.outputs[0].live == underlying.live && store.outputs[0].visibleMedia == underlying.visibleMedia)
        try run("set_output_theme_override", ["output_id": "stage", "kind": "announcement", "mode": "theme", "theme_id": "theme-lower-third"])
        let styled = store.outputs[1].channels!.announcement!
        precondition(styled.slide.objects.contains { $0.themeDecoration == true } && styled.itemKind == .song)
        let state = try run("get_output_state", ["output_id": "main"])["output"] as! JSONRecord
        precondition(state["playback_slide_id"] as? String == first)
        try run("next_slide", ["output_id": "main"])
        precondition(store.outputs[0].live?.slide.id == second && store.outputs[1].live == underlying.live)
        precondition(store.servicePlaybackSlideID == first)
        try run("set_output_look", ["output_id": "stage", "visible_layers": ["slide", "media"]])
        precondition(store.outputs[1].channels?.announcement == nil && store.outputs[1].playbackSlideID(in: store.service) == first)

        try run("set_live_draft", ["show_all_slides": true, "slide_id": "psalm-23-2"])
        try run("send_live_draft", ["output_id": "main"])
        let oneOff = store.outputs[0].channels!.announcement!
        precondition(oneOff.slide.id == "psalm-23-2" && oneOff.hasExplicitDestination == true && oneOff.followsServiceTiming != true)
        precondition(store.outputs[0].live?.slide.id == second)
        let filtered = try run("set_live_draft", ["show_all_slides": false])
        precondition(filtered["ready"] as? Bool == false && filtered["slide_id"] as? String == "")
        try run("set_live_draft", ["slide_id": first])
        try run("send_live_draft_to_service")
        try run("reset_output_look", ["output_id": "stage"])
        let shared = store.outputs[1].channels!.announcement!
        precondition(shared.takeID == store.outputs[0].channels?.announcement?.takeID && shared.hasExplicitDestination == true && shared.followsServiceTiming == true)

        try run("open_live_controls", ["channel": "slide", "output_id": "main"])
        try run("set_live_draft", ["slide_id": first])
        try run("send_live_draft")
        precondition(store.outputs[0].live?.slide.id == first && store.outputs[0].live?.itemKind == .song)
        try run("show_slide", ["output_id": "main", "slide_id": "welcome-1"])
        precondition(store.outputs[0].live?.slide.id == "welcome-1")
        for output in store.outputs {
            try run("set_output_look", ["output_id": output.id, "follows_service": false])
        }
        let independent = try run("get_live_draft")
        precondition(independent["ready"] as? Bool == true && independent["can_send_to_following"] as? Bool == false)
        precondition(independent["following_output_ids"] as? [String] == [])
        print("Announcement designation, legacy routing, direct and following displays, composer and persistence passed.")
    }
}
