import SwiftUI

/// Grid, snapping and center guides for the slide and theme canvases. These are operator preferences, not slide content.
@MainActor
final class EditorCanvasOptions: ObservableObject {
    static let shared = EditorCanvasOptions()
    private let defaults = ScreensPreferences.current
    @Published private(set) var showsGrid: Bool
    @Published private(set) var snaps: Bool
    @Published private(set) var showsGuides: Bool
    /// Grid spacing in pixels on the 1920 × 1080 canvas.
    @Published private(set) var gridSize: Double

    private init() {
        showsGrid = defaults.bool(forKey: "studio.editor.grid")
        snaps = defaults.bool(forKey: "studio.editor.snap")
        showsGuides = defaults.object(forKey: "studio.editor.guides") as? Bool ?? true
        gridSize = defaults.object(forKey: "studio.editor.grid_size") as? Double ?? 60
    }

    /// The nearest grid line or canvas center within reach, as a fraction of the slide.
    func snapped(_ value: Double, along length: Double) -> Double {
        guard snaps else { return value }
        let reach = 12 / length
        if abs(value - 0.5) < reach { return 0.5 }
        let step = gridSize / length
        let nearest = (value / step).rounded() * step
        return abs(nearest - value) < reach ? min(1, max(0, nearest)) : value
    }

    func dragShift(in slide: StudioSlide, object: SlideObject, members: [Int], dx: Double, dy: Double) -> (x: Double, y: Double) {
        let shift = slide.constrainedMove(members, dx: dx, dy: dy)
        guard snaps else { return shift }
        return slide.constrainedMove(members, dx: snapped(object.x + shift.x, along: 1920) - object.x,
                                     dy: snapped(object.y + shift.y, along: 1080) - object.y)
    }

    func register(in store: StudioStore) {
        let fields = [
            CommandField("show_grid", "boolean", "Draw a grid over the slide and theme canvases.", required: false),
            CommandField("snap", "boolean", "Snap dragged objects to the grid and to the canvas center.", required: false),
            CommandField("show_guides", "boolean", "Show center guides while an object is dragged across the middle of the canvas.", required: false),
            CommandField("grid_size", "number", "Grid spacing in pixels on the 1920 × 1080 canvas.", required: false, min: 10, max: 540)
        ]
        let result = CommandField.structure(fields.map { CommandField($0.name, schema: $0.schema) })
        let state = { [self] () -> JSONRecord in
            ["show_grid": showsGrid, "snap": snaps, "show_guides": showsGuides, "grid_size": gridSize]
        }
        store.registerNativeTool(name: "get_editor_canvas", description: "Read the grid, snapping and guide settings of the slide and theme editors.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "set_editor_canvas", description: "Change the grid, snapping and guide settings of the slide and theme editors. Omitted settings are kept.",
                                 inputs: CommandField.structure(fields), outputSchema: result) { [self] args in
            if let value = args["grid_size"] as? NSNumber {
                guard (10...540).contains(value.doubleValue) else { throw StudioError("Choose a grid size from 10 to 540 pixels.") }
                gridSize = value.doubleValue
                defaults.set(gridSize, forKey: "studio.editor.grid_size")
            }
            if let value = args["show_grid"] as? Bool { showsGrid = value; defaults.set(value, forKey: "studio.editor.grid") }
            if let value = args["snap"] as? Bool { snaps = value; defaults.set(value, forKey: "studio.editor.snap") }
            if let value = args["show_guides"] as? Bool { showsGuides = value; defaults.set(value, forKey: "studio.editor.guides") }
            return state()
        }
        store.registerNativeTool(name: "drag_editor_object", description: "Move a slide object or theme element by dragging its center. Uses the editor’s current grid snapping and stops at the canvas edges. Grouped slide objects move together. Choose exactly one slide_id or theme_id.",
                                 inputs: CommandField.structure([
                                    CommandField("slide_id", "string", "Slide ID from get_service.", required: false),
                                    CommandField("theme_id", "string", "Layout ID from list_presentation_themes.", required: false),
                                    CommandField("object_id", "string", "Object ID from the slide or the theme’s elements."),
                                    CommandField("dx", "number", "Distance to drag horizontally, as a fraction of canvas width."),
                                    CommandField("dy", "number", "Distance to drag vertically, as a fraction of canvas height.")
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("x", "number", "Resulting horizontal center from 0 to 1."),
                                    CommandField("y", "number", "Resulting vertical center from 0 to 1.")
                                 ])) { [weak store, self] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let slideID = args["slide_id"] as? String
            let themeID = args["theme_id"] as? String
            let slide: StudioSlide
            switch (slideID, themeID) {
            case (let id?, nil):
                guard let target = store.service.items.lazy.compactMap({ $0.slides.first { $0.id == id } }).first else {
                    throw StudioError("Choose a slide in the service.")
                }
                slide = target
            case (nil, let id?):
                guard let theme = store.presentationThemes.first(where: { $0.id == id }) else { throw StudioError("Choose a theme layout.") }
                slide = theme.editorSlide
            default: throw StudioError("Choose exactly one slide or theme layout.")
            }
            guard let objectID = args["object_id"] as? String, let object = slide.objects.first(where: { $0.id == objectID }),
                  let dx = args["dx"] as? NSNumber, let dy = args["dy"] as? NSNumber else { throw StudioError("Choose an object and drag distance.") }
            let members = try slide.indicesForSelection([object.id], includeGroups: slideID != nil)
            let shift = dragShift(in: slide, object: object, members: members, dx: dx.doubleValue, dy: dy.doubleValue)
            let x = object.x + shift.x, y = object.y + shift.y
            if let slideID {
                try store.perform("move_slide_objects", ["slide_id": slideID, "object_ids": [object.id], "dx": shift.x, "dy": shift.y])
            } else if let themeID {
                try store.perform("edit_theme_element", ["theme_id": themeID, "element_id": object.id, "x": x, "y": y])
            }
            return ["x": x, "y": y]
        }
    }
}

/// Grid lines drawn over a canvas of the given size.
struct EditorCanvasGrid: View {
    let stage: CGSize
    let gridSize: Double

    var body: some View {
        Canvas { context, size in
            let step = max(4, size.width * gridSize / 1920)
            var path = Path()
            var x = step
            while x < size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y = step
            while y < size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            context.stroke(path, with: .color(.white.opacity(0.12)), lineWidth: 0.5)
        }
        .frame(width: stage.width, height: stage.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
