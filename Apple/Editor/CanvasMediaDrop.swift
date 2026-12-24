import SwiftUI

/// Images and videos dropped on the canvas. On a slide the operator chooses between the background and an object at the
/// place they were dropped. A theme, stage layout or overlay has no such background, so they go right where they fall.
@MainActor
final class CanvasMediaDrop: ObservableObject {
    static let shared = CanvasMediaDrop()

    struct Pending {
        let target: JSONRecord
        let assets: [JSONRecord]
        let x: Double
        let y: Double
    }
    /// What was dropped, while the canvas asks where it goes.
    @Published private(set) var pending: Pending?

    func register(in store: StudioStore) {
        store.registerNativeTool(name: "get_canvas_drop", description: "Read the question the slide editor asks after images or videos are dropped on the canvas: make it the slide's background, or place it there.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([
                                    CommandField("asking", "boolean", "The question is showing."),
                                    CommandField("count", "integer", "How many files were dropped.", required: false),
                                    CommandField("x", "number", "Where, as a fraction of the width.", required: false),
                                    CommandField("y", "number", "Where, as a fraction of the height.", required: false)
                                 ]), readOnly: true) { [self] _ in
            guard let pending else { return ["asking": false] }
            return ["asking": true, "count": pending.assets.count, "x": pending.x, "y": pending.y]
        }
        store.registerNativeTool(name: "finish_canvas_drop", description: "Answer the question the slide editor asks after a drop, as its Place here, Background and close buttons do. To place media without a drop, use place_editor_media or place_media.",
                                 inputs: CommandField.structure([CommandField("choice", "string", "Where it goes.", choices: ["place", "background", "cancel"])]),
                                 outputSchema: CommandField.structure([CommandField("object_ids", "array", "Objects placed.", items: ["type": "string"])])) { [self, weak store] args in
            guard let store, let drop = pending else { throw StudioError("Nothing was dropped on the canvas.") }
            pending = nil
            switch args["choice"] as? String {
            case "place": return ["object_ids": try place(drop, in: store)]
            case "background":
                guard drop.assets.count == 1 else { throw StudioError("Choose one image or video for the background.") }
                try store.perform("place_media", drop.target.merging(["target": "background", "assets": drop.assets]) { _, new in new })
                return ["object_ids": [String]()]
            default: return ["object_ids": [String]()]
            }
        }
    }

    /// Forgets a drop when the slide it fell on is no longer open.
    func leave() { if pending != nil { pending = nil } }

    func receive(_ providers: [NSItemProvider], x: Double, y: Double, on target: JSONRecord, in store: StudioStore) -> Bool {
        guard !providers.isEmpty else { return false }
        let service = store.service.id
        Task {
            do {
                var assets: [JSONRecord] = []
                for provider in providers { assets.append(try await DeskMediaFiles.resolve(provider)) }
                guard store.service.id == service else { throw StudioError("The active service changed. Drop it again on the slide you want.") }
                try drop(assets, x: x, y: y, on: target, in: store)
            } catch { ServiceFiles.shared.issue = error.localizedDescription }
        }
        return true
    }

    func drop(_ assets: [JSONRecord], x: Double, y: Double, on target: JSONRecord, in store: StudioStore) throws {
        guard !assets.contains(where: { $0["slide_id"] != nil }) else { throw StudioError("Drop a slide in the strip under the canvas, or on a presentation.") }
        let drop = Pending(target: target, assets: assets, x: min(1, max(0, x)), y: min(1, max(0, y)))
        if target["slide_id"] == nil {
            _ = try place(drop, in: store)
        } else if assets.count == 1, assets[0]["theme"] != nil {
            // A built-in design can only be a background.
            try store.perform("place_media", target.merging(["target": "background", "assets": assets]) { _, new in new })
        } else {
            pending = drop
        }
    }

    private func place(_ drop: Pending, in store: StudioStore) throws -> [String] {
        let made = try store.perform("place_editor_media", drop.target.merging(["assets": drop.assets, "x": drop.x, "y": drop.y]) { _, new in new })
        let ids = made["object_ids"] as? [String] ?? []
        try EditorObjects.selectIfOpen(ids, on: drop.target, in: store)
        return ids
    }
}

/// The question after a drop on a slide, beside the place it fell.
struct CanvasDropQuestion: View {
    let count: Int
    let run: DeskRun

    var body: some View {
        HStack(spacing: 6) {
            Button("Place here") { run("finish_canvas_drop", ["choice": "place"]) }.buttonStyle(DeskControl(primary: true))
                .accessibilityIdentifier("canvas-drop-place")
            if count == 1 {
                Button("Background") { run("finish_canvas_drop", ["choice": "background"]) }.buttonStyle(DeskControl())
                    .accessibilityIdentifier("canvas-drop-background")
            }
            Button { run("finish_canvas_drop", ["choice": "cancel"]) } label: { Image(systemName: "xmark") }
                .buttonStyle(DeskIconButton()).deskIcon("Don't add it")
        }
        .fixedSize().padding(8)
        .deskGlass(in: Desk.panelShape)
    }
}
