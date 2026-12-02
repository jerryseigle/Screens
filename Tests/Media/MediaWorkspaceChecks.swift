import AppKit
import AVFoundation
import SwiftUI
@testable import Screens

/// Pass a JPEG/PNG image and a short MP4/MOV with changing frames.
@main
struct MediaWorkspaceChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        guard args.count == 3 else { throw StudioError("Supply an image and movie fixture.") }
        let store = StudioStore(storageURL: nil)
        let source = URL(fileURLWithPath: args[1])
        let motion = URL(fileURLWithPath: args[2])
        let original = store.selectedSlide!
        let item = store.selectedItem!
        let expected = try DeskMediaFiles.record(file: source)
        let imported = try await DeskMediaFiles.resolve(NSItemProvider(object: source as NSURL))
        precondition(imported["data"] as? String == expected["data"] as? String)

        try store.perform("show_slide", ["output_id":"main", "slide_id":original.id])
        // The center of a slide assigns its Media layer. An insertion edge creates a new cue.
        try DeskMediaFiles.apply([imported], to: .background(original.id), store: store)
        let asset = store.media(for: store.selectedSlide!)!
        precondition(store.outputs[0].live?.slide.backgroundMediaID == nil)
        let ref = try await DeskMediaFiles.resolve(DeskDrag.provider(type: DeskDrag.asset, value: asset.id))
        let movie = try DeskMediaFiles.record(file: motion)
        try DeskMediaFiles.apply([ref, movie], to:.append(item.id), store:store)
        precondition(store.selectedItem!.slides.count == item.slides.count + 2 && store.service.media.count == 2)
        let clip = store.media(for: store.selectedSlide!)!
        precondition(clip.isMovie && MovieFrames.shared.frame(asset: clip, moving: false) != nil)
        let snapshot = store.service
        do {
            try DeskMediaFiles.apply([ref, ["media_id":"missing"]], to:.append(item.id), store:store)
            throw Failure.unexpectedSuccess
        } catch is StudioError { precondition(store.service == snapshot) }
        let movedID = store.selectedSlide!.id
        let moved = try await DeskMediaFiles.resolve(DeskDrag.provider(type:DeskDrag.slide, value:movedID))
        try DeskMediaFiles.apply([moved], to: .insert(item: item.id, before: original.id), store: store)
        precondition(store.selectedItem!.slides.first?.id == movedID)
        try store.perform("undo")
        precondition(store.service == snapshot)
        let originalOrder = item.slides.map(\.id)
        let neighbor = store.selectedItem!.slides[1]
        try DeskMediaFiles.apply([ref], to: .insert(item: item.id, before: neighbor.id), store: store)
        let inserted = store.selectedItem!.slides[1]
        precondition(inserted.id != neighbor.id && inserted.backgroundMediaID == asset.id)
        precondition(store.selectedItem!.slides[2] == neighbor)
        precondition(store.selectedItem!.slides.filter { originalOrder.contains($0.id) }.map(\.id) == originalOrder)
        try store.perform("undo")
        precondition(store.service == snapshot)
        let theme = try await DeskMediaFiles.resolve(DeskDrag.provider(type:DeskDrag.asset,value:"theme:forest"))
        try DeskMediaFiles.apply([theme],to:.background(original.id),store:store)
        let updated = store.service.items.flatMap(\.slides).first { $0.id == original.id }!
        precondition(updated.theme == .forest && updated.backgroundMediaID == nil)
        let serviceBeforePlayback = store.service
        let selectionBeforePlayback = store.selectedSlide?.id
        let main = store.outputs[0]
        let photo = MediaLibraryItem.asset(asset)
        try store.perform("show_media", photo.playbackFields(on: "stage"))
        precondition(MediaLibraryItem.playingID(on: store.outputs[1]) == photo.id)
        precondition(store.outputs[0] == main && store.service == serviceBeforePlayback)
        precondition(store.selectedSlide?.id == selectionBeforePlayback)
        let playingPhoto = store.outputs[1].visibleMedia?.takeID
        try store.perform("add_slide", ["item_id": item.id, "text": "Next verse"])
        let unassigned = store.selectedSlide!
        precondition(!unassigned.hasAssignedMedia)
        try store.perform("show_slide", ["output_id": "stage", "slide_id": unassigned.id])
        precondition(store.outputs[1].visibleMedia?.takeID == playingPhoto)
        try store.perform("show_slide", ["output_id": "stage", "slide_id": updated.id])
        precondition(MediaLibraryItem.playingID(on: store.outputs[1]) == MediaLibraryItem.theme(.forest).id)
        try store.perform("clear_slide_media", ["slide_id": updated.id])
        precondition(store.selectedSlide?.hasAssignedMedia == false)
        try store.perform("clear_output_channel", ["output_id": "stage", "channel": "media"])
        precondition(MediaLibraryItem.playingID(on: store.outputs[1]) == nil)
        let portable = try store.perform("export_service")
        let other = StudioStore(storageURL:nil)
        try other.perform("import_service", portable)
        precondition(other.service == store.service)
        print("Media browser playback, slide media assignment, native file drops, media slides, video posters, reorder, output isolation, undo and portable services passed.")
    }
    private enum Failure: Error { case unexpectedSuccess }
}
