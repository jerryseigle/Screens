import AppKit
import Foundation
@testable import Screens

@main
struct WebRemotePlaybackChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let store = StudioStore(storageURL: nil)
        let remote = WebRemoteModel(store: store)
        let sunday = store.service
        let song = store.selectedItem!
        let slide = song.slides[1], following = song.slides[2]

        func state() throws -> JSONRecord { try store.perform("get_web_remote_state") }
        func firstPreview() throws -> String {
            let record = try state()
            let service = (record["services"] as! [JSONRecord]).first { $0["id"] as? String == sunday.id }!
            let item = (service["items"] as! [JSONRecord]).first { $0["id"] as? String == song.id }!
            return (item["slides"] as! [JSONRecord])[1]["thumbnail"] as! String
        }

        let originalPath = try firstPreview()
        let jpeg = try remote.thumbnail(path: originalPath)
        precondition(jpeg.starts(with: [0xff, 0xd8]))
        let image = NSBitmapImageRep(data: jpeg)!
        precondition(image.pixelsWide == 448 && image.pixelsHigh == 252)
        precondition(store.servicePlaybackTakeID == nil)

        try store.perform("set_output_look", ["output_id": "stage", "follows_service": false])
        try store.perform("take_web_remote_slide", ["service_id": sunday.id, "item_id": song.id, "slide_id": slide.id])
        let taken = try state()
        precondition(taken["liveSlideId"] as? String == slide.id && taken["nextSlideId"] as? String == following.id)
        precondition(store.outputs.first { $0.id == "stage" }?.live == nil)

        let saved = try store.perform("save_library_presentation", ["item_id": song.id])["library_id"] as! String
        try store.perform("new_service", ["title": "Second service"])
        let other = store.service
        let beforeInvalid = store.servicePlaybackTakeID
        do {
            try store.perform("take_web_remote_slide", ["service_id": sunday.id, "item_id": song.id, "slide_id": "missing"])
            preconditionFailure("Stale cue was accepted")
        } catch {}
        precondition(store.service == other && store.servicePlaybackTakeID == beforeInvalid)
        _ = try state()
        precondition(store.service == other)

        let payload = try JSONSerialization.data(withJSONObject: ["itemId": saved, "slideId": slide.id, "serviceId": NSNull()])
        _ = try remote.take(data: payload)
        let libraryLive = try state()
        precondition(store.service == other && libraryLive["liveItemId"] as? String == saved)
        precondition(libraryLive["liveServiceId"] is NSNull)
        precondition(libraryLive["nextSlideId"] as? String == following.id)
        try store.perform("clear_output", ["output_id": "main"])
        let cleared = try state()
        precondition(cleared["liveSlideId"] is NSNull)

        try store.perform("take_web_remote_slide", ["service_id": sunday.id, "item_id": song.id, "slide_id": slide.id])
        precondition(store.service.id == sunday.id && store.servicePlaybackSlideID == slide.id)
        try store.perform("set_slide_auto_advance", ["slide_id": slide.id, "seconds": 0.1])
        try store.perform("save_library_presentation", ["item_id": song.id])
        try store.perform("open_library_service", ["service_id": other.id])
        _ = try remote.take(data: payload)
        try await Task.sleep(for: .milliseconds(500))
        let advanced = try state()
        precondition(advanced["liveSlideId"] as? String == following.id && advanced["liveItemId"] as? String == saved)
        precondition(store.service == other)
        print("Verified web previews, stale cues, independent displays, service switching, clear, and timed saved-library playback.")
    }
}
