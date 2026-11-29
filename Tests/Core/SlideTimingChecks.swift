import Foundation

@main
@MainActor
struct SlideTimingChecks {
    static func main() async throws {
        try await checkSharedAndDirectPlayback()
        try await checkIndependentChannels()
        try await checkCancellation()
        try await checkLoopAndRoundTrip()
        print("Slide timing checks passed.")
    }

    static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw StudioError(message) }
    }

    // Yield the main actor so the same scheduled tasks that drive the app can fire.
    static func waitFor(_ message: String, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw StudioError(message) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func setHold(_ seconds: Double, for slide: String, in store: StudioStore) throws {
        try store.perform("set_slide_auto_advance", ["slide_id": slide, "seconds": seconds])
    }

    static func pending(_ store: StudioStore, _ output: String, _ channel: String = "slide") throws -> String? {
        let result = try store.perform("get_output_auto_advance", ["output_id": output, "channel": channel])
        let next = result["next_slide_id"] as? String
        try expect(result["running"] as? Bool == (next != nil), "The pending cue and running status disagree.")
        return next
    }

    static func checkSharedAndDirectPlayback() async throws {
        let store = StudioStore(storageURL: nil)
        try setHold(0.1, for: "vision-1", in: store)
        try store.perform("take_service_slide", ["slide_id": "vision-1"])
        try expect(store.outputs[0].live?.takeID == store.outputs[1].live?.takeID, "Followers started different clocks.")
        try store.perform("select_slide", ["slide_id": "psalm-23-3"])
        try await waitFor("The following displays did not advance together.") {
            store.outputs.allSatisfy { $0.live?.slide.id == "vision-2" }
        }
        try expect(store.outputs[0].live?.takeID == store.outputs[1].live?.takeID, "The automatic service take split the group.")
        try expect(store.selectedSlide?.id == "psalm-23-3", "Automatic playback moved the draft selection.")
        try expect(store.servicePlaybackSlideID == "vision-2", "The shared service position was left behind.")

        try store.perform("take_service_slide", ["slide_id": "vision-1"])
        try setHold(0.1, for: "psalm-23-1", in: store)
        try store.perform("show_slide", ["output_id": "stage", "slide_id": "psalm-23-1"])
        try await waitFor("A direct send and a following output did not advance independently.") {
            store.outputs[0].live?.slide.id == "vision-2" && store.outputs[1].live?.slide.id == "psalm-23-2"
        }
        try expect(store.servicePlaybackSlideID == "vision-2", "A direct send stole the shared service position.")
    }

    static func checkIndependentChannels() async throws {
        let store = StudioStore(storageURL: nil)
        for number in [2, 4] {
            try store.perform("edit_slide", ["slide_id": "amazing-grace-\(number)", "announcement_mode": "include"])
        }
        for number in [1, 2] { try setHold(0.1, for: "amazing-grace-\(number)", in: store) }
        try store.perform("take_service_slide", ["slide_id": "amazing-grace-1"])
        try store.perform("take_service_slide", ["slide_id": "amazing-grace-2"])
        try expect(try pending(store, "main") == "amazing-grace-3", "Main playback must skip announcement slides.")
        try expect(try pending(store, "main", "announcement") == "amazing-grace-4", "Announcement playback must skip main slides.")
        try await waitFor("The main and announcement sequences did not advance on both displays.") {
            store.outputs.allSatisfy { $0.live?.slide.id == "amazing-grace-3" && $0.channels?.announcement?.slide.id == "amazing-grace-4" }
        }
        try expect(store.servicePlaybackSlideID == "amazing-grace-4", "The older main cue took over the current service position.")

        try store.perform("show_output_slide_channel", ["channel": "announcement", "output_id": "stage", "slide_id": "amazing-grace-1"])
        try expect(try pending(store, "stage", "announcement") == "amazing-grace-2", "An explicitly routed deck skipped a slide.")
        try setHold(0, for: "amazing-grace-2", in: store)
        try await waitFor("Direct announcement playback did not advance.") {
            store.outputs[1].channels?.announcement?.slide.id == "amazing-grace-2"
        }
        try expect(store.outputs[1].live?.slide.id == "amazing-grace-3", "An announcement replaced the stage slide.")
        try expect(store.outputs[0].channels?.announcement?.slide.id == "amazing-grace-4", "A direct announcement affected the other display.")
    }

    static func checkCancellation() async throws {
        let store = StudioStore(storageURL: nil)
        try setHold(0.1, for: "vision-1", in: store)
        try store.perform("take_service_slide", ["slide_id": "vision-1"])
        try setHold(0, for: "vision-1", in: store)
        try expect(try pending(store, "main") == nil, "Off left the slide timer running.")
        try await Task.sleep(for: .milliseconds(250))
        try expect(store.outputs.allSatisfy { $0.live?.slide.id == "vision-1" }, "An old timer fired after switching to Off.")

        try setHold(0.1, for: "vision-1", in: store)
        try store.perform("clear_output_channel", ["output_id": "main", "channel": "slide"])
        try store.perform("clear_output", ["output_id": "stage"])
        try expect(try pending(store, "main") == nil && pending(store, "stage") == nil, "Clearing left a timer armed.")
        try await Task.sleep(for: .milliseconds(250))
        try expect(!store.outputs[0].isActive(.slide) && !store.outputs[1].hasContent, "An expired timer restored cleared content.")

        try store.perform("take_service_slide", ["slide_id": "vision-1"])
        try store.perform("set_output_look", ["output_id": "stage", "follows_service": false])
        try await waitFor("The remaining follower did not advance.") { store.outputs[0].live?.slide.id == "vision-2" }
        try expect(store.outputs[1].live?.slide.id == "vision-1", "An output advanced after leaving the service group.")
    }

    static func checkLoopAndRoundTrip() async throws {
        let store = StudioStore(storageURL: nil)
        try store.perform("set_presentation_auto_advance", ["item_id": "vision", "seconds": 0.1, "loop": true])
        try setHold(0, for: "vision-1", in: store)
        let exported = try store.perform("export_service")
        let imported = StudioStore(storageURL: nil)
        try imported.perform("import_service", exported)
        try expect(imported.service == store.service, "The exported service lost slide holds or loop settings.")
        try imported.perform("take_service_slide", ["slide_id": "vision-2"])
        try expect(try pending(imported, "main") == "vision-1", "Looping did not wrap within the presentation.")
        try await waitFor("The loop did not fire.") { imported.servicePlaybackSlideID == "vision-1" }
        try expect(try pending(imported, "main") == nil, "A manual slide unexpectedly continued the loop.")

        try imported.perform("set_presentation_auto_advance", ["item_id": "vision", "loop": false])
        try imported.perform("take_service_slide", ["slide_id": "vision-2"])
        try expect(try pending(imported, "main") == nil, "A nonlooping presentation scheduled a cue past its end.")
        try await Task.sleep(for: .milliseconds(250))
        try expect(imported.servicePlaybackSlideID == "vision-2", "Playback crossed the presentation boundary.")
    }
}
