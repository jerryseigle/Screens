import SwiftUI

extension LinkedTextSource {
    @MainActor static func editorSource(for slide: StudioSlide, in store: StudioStore, isTheme: Bool) -> Self {
        guard !isTheme, let item = store.service.items.first(where: { item in item.slides.contains { $0.id == slide.id } }) else {
            return Self()
        }
        return Self(slideLabel: slide.label, presentationTitle: item.title, serviceTitle: store.service.title,
                    songCredits: item.songCredits?.displayLine)
    }
}

/// Grid, snapping and alignment guides for the slide and theme canvases. These are operator preferences, not slide content.
@MainActor
final class EditorCanvasOptions: ObservableObject {
    static let shared = EditorCanvasOptions()
    private let defaults = ScreensPreferences.current
    @Published private(set) var showsGrid: Bool
    @Published private(set) var snaps: Bool
    /// Alignment guides appear while an object is dragged or resized, and pull it into line.
    @Published private(set) var showsGuides: Bool
    @Published private(set) var centerGuides: Bool
    @Published private(set) var edgeGuides: Bool
    /// Grid spacing in pixels on the 1920 × 1080 canvas.
    @Published private(set) var gridSize: Double
    private struct TextMeasurement {
        let object: SlideObject
        let words: String
        let height: Double
    }
    private var measuredSlideID: String?
    private var measurements: [String: TextMeasurement] = [:]

    private init() {
        showsGrid = defaults.bool(forKey: "studio.editor.grid")
        snaps = defaults.bool(forKey: "studio.editor.snap")
        showsGuides = defaults.object(forKey: "studio.editor.guides") as? Bool ?? true
        centerGuides = defaults.object(forKey: "studio.editor.center_guides") as? Bool ?? true
        edgeGuides = defaults.object(forKey: "studio.editor.edge_guides") as? Bool ?? true
        gridSize = defaults.object(forKey: "studio.editor.grid_size") as? Double ?? 60
    }

    /// Use the same canvas dimensions even if the editor is closed or another layout shares this element ID.
    func naturalHeight(of object: SlideObject, in slideID: String, source: LinkedTextSource) -> Double? {
        guard object.usesNaturalCanvasHeight else { return nil }
        if measuredSlideID != slideID {
            measurements.removeAll(keepingCapacity: true)
            measuredSlideID = slideID
        }
        let words = source.words(for: object)
        if let saved = measurements[object.id], saved.object == object, saved.words == words { return saved.height }
        let height = SlideObjectArtwork.naturalTextHeight(of: object, words: words)
        measurements[object.id] = TextMeasurement(object: object, words: words, height: height)
        return height
    }

    func resolvedHeights(in slide: StudioSlide, source: LinkedTextSource = LinkedTextSource()) -> [String: Double] {
        var heights: [String: Double] = [:]
        for object in slide.objects {
            heights[object.id] = naturalHeight(of: object, in: slide.id, source: source)
        }
        return heights
    }

    /// What pulls a dragged object into place. Holding Command while dragging on Mac turns all of it off.
    func guideOptions(snapping: Bool = true) -> CanvasGuideOptions {
        guard snapping else { return .free }
        return CanvasGuideOptions(centers: showsGuides && centerGuides, edges: showsGuides && edgeGuides, gridSpacing: snaps ? gridSize : nil)
    }

    /// The nearest grid line or canvas center within reach, as a fraction of the slide.
    func snapped(_ value: Double, along length: Double) -> Double {
        guard snaps else { return value }
        return CanvasAlignment.gridPosition(value, along: length, spacing: gridSize) ?? value
    }

    func placement(in slide: StudioSlide, object: SlideObject, members: [Int], dx: Double, dy: Double,
                   snapping: Bool = true, constrainAxis: Bool = false, source: LinkedTextSource = LinkedTextSource()) -> CanvasPlacement {
        let options = guideOptions(snapping: snapping)
        return slide.placement(moving: members, primary: object, dx: dx, dy: dy, options: options,
                               drawnHeights: options.usesGuides ? resolvedHeights(in: slide, source: source) : [:], constrainAxis: constrainAxis)
    }

    func resized(_ object: SlideObject, in slide: StudioSlide, _ change: CanvasResize, snapping: Bool = true,
                 source: LinkedTextSource = LinkedTextSource()) -> (object: SlideObject, guides: [CanvasGuide]) {
        let options = guideOptions(snapping: snapping)
        let drawnHeights = resolvedHeights(in: slide, source: source)
        let targets = options.usesGuides ? CanvasTargets(slide: slide, excluding: [object.id], options: options, drawnHeights: drawnHeights) : nil
        return object.resized(change, drawnHeight: drawnHeights[object.id], targets: targets) { next in
            self.naturalHeight(of: next, in: slide.id, source: source)
        }
    }

    func register(in store: StudioStore) {
        let fields = [
            CommandField("show_grid", "boolean", "Draw a grid over the slide and theme canvases.", required: false),
            CommandField("snap", "boolean", "Snap dragged objects’ centers to the grid and to the canvas center.", required: false),
            CommandField("show_guides", "boolean", "Show alignment guides while an object is dragged or resized, and pull it into line when it comes close.", required: false),
            CommandField("center_guides", "boolean", "When show_guides is on, align centers with the slide and other objects. The preference is kept when guides are off.", required: false),
            CommandField("edge_guides", "boolean", "When show_guides is on, align edges with the slide and other objects. The preference is kept when guides are off.", required: false),
            CommandField("grid_size", "number", "Grid spacing in pixels on the 1920 × 1080 canvas.", required: false, min: 10, max: 540)
        ]
        let result = CommandField.structure(fields.map { CommandField($0.name, schema: $0.schema) })
        let state = { [self] () -> JSONRecord in
            ["show_grid": showsGrid, "snap": snaps, "show_guides": showsGuides, "center_guides": centerGuides, "edge_guides": edgeGuides, "grid_size": gridSize]
        }
        store.registerNativeTool(name: "get_editor_canvas", description: "Read the grid, snapping and alignment guide settings of the slide and theme editors.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "set_editor_canvas", description: "Change the grid, snapping and alignment guide settings of the slide and theme editors. Omitted settings are kept.",
                                 inputs: CommandField.structure(fields), outputSchema: result) { [self] args in
            if let value = args["grid_size"] as? NSNumber {
                guard (10...540).contains(value.doubleValue) else { throw StudioError("Choose a grid size from 10 to 540 pixels.") }
                gridSize = value.doubleValue
                defaults.set(gridSize, forKey: "studio.editor.grid_size")
            }
            if let value = args["show_grid"] as? Bool { showsGrid = value; defaults.set(value, forKey: "studio.editor.grid") }
            if let value = args["snap"] as? Bool { snaps = value; defaults.set(value, forKey: "studio.editor.snap") }
            if let value = args["show_guides"] as? Bool { showsGuides = value; defaults.set(value, forKey: "studio.editor.guides") }
            if let value = args["center_guides"] as? Bool { centerGuides = value; defaults.set(value, forKey: "studio.editor.center_guides") }
            if let value = args["edge_guides"] as? Bool { edgeGuides = value; defaults.set(value, forKey: "studio.editor.edge_guides") }
            return state()
        }

        let targetFields = [
            CommandField("slide_id", "string", "Slide ID from get_service.", required: false),
            CommandField("theme_id", "string", "Layout ID from list_presentation_themes.", required: false),
            CommandField("object_id", "string", "Object ID from the slide or the theme’s elements.")
        ]
        let snapField = CommandField("snap", "boolean", "Use the editor’s alignment guides and grid for this change. False places the object exactly, like holding Command while dragging on Mac. Default true.", required: false)
        let previewField = CommandField("preview_only", "boolean", "Calculate the geometry and guides you would see while dragging, without saving an edit or changing selection or undo history. Default false.", required: false)
        let guidesField = CommandField("guides", "array", "Alignment guides the object now sits on, as the editor draws them.", items: CanvasGuide.schema)
        // Takes the store as an argument so the registered handlers keep only a weak reference to it.
        func target(_ args: JSONRecord, in store: StudioStore) throws -> (slide: StudioSlide, object: SlideObject, slideID: String?, themeID: String?) {
            let slideID = args["slide_id"] as? String
            let themeID = args["theme_id"] as? String
            let slide: StudioSlide
            switch (slideID, themeID) {
            case (let id?, nil):
                guard let found = store.service.items.lazy.compactMap({ $0.slides.first { $0.id == id } }).first else {
                    throw StudioError("Choose a slide in the service.")
                }
                slide = found
            case (nil, let id?):
                guard let theme = store.presentationThemes.first(where: { $0.id == id }) else { throw StudioError("Choose a theme layout.") }
                slide = theme.editorSlide
            default: throw StudioError("Choose exactly one slide or theme layout.")
            }
            guard let id = args["object_id"] as? String, let object = slide.objects.first(where: { $0.id == id }) else {
                throw StudioError("Choose an object on this slide or layout.")
            }
            return (slide, object, slideID, themeID)
        }

        store.registerNativeTool(name: "get_editor_object_geometry", description: "Read the size, center, rotation and resize handles of an object on a slide or theme layout. Text at its natural height is measured with the editor's text layout. Choose exactly one slide_id or theme_id.",
                                 inputs: CommandField.structure(targetFields + [
                                    CommandField("canvas_width", "number", "Optional width of the displayed slide canvas in screen points. The editor hides middle handles that would crowd the corners at that size. Omit for all applicable handles.", required: false, min: 1)
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("x", "number", "Horizontal center as a fraction of canvas width."),
                                    CommandField("y", "number", "Vertical center as a fraction of canvas height."),
                                    CommandField("width", "number", "Width before rotation as a fraction of canvas width."),
                                    CommandField("height", "number", "Effective height before rotation as a fraction of canvas height."),
                                    CommandField("angle", "number", "Clockwise rotation in degrees."),
                                    CommandField("natural_height", "boolean", "Whether text determines its own height."),
                                    CommandField("resize_handles", "array", "Handles for this object when selected. Hidden and locked objects have none.", items: ["type": "string", "enum": CanvasHandle.allCases.map(\.rawValue)])
                                 ]), readOnly: true) { [weak store, self] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (slide, object, _, themeID) = try target(args, in: store)
            let source = LinkedTextSource.editorSource(for: slide, in: store, isTheme: themeID != nil)
            let natural = object.usesNaturalCanvasHeight
            let height = naturalHeight(of: object, in: slide.id, source: source)
            let size = object.canvasSize(drawnHeight: height)
            let scale = (args["canvas_width"] as? NSNumber).map { $0.doubleValue / CanvasAlignment.width }
            let handles = object.isLocked || object.hidden == true ? [] : CanvasHandle.handles(
                for: object.elementKind, width: scale.map { size.width * $0 } ?? .infinity, height: scale.map { size.height * $0 } ?? .infinity)
            return ["x": object.x, "y": object.y, "width": size.width / CanvasAlignment.width, "height": size.height / CanvasAlignment.height,
                    "angle": object.angle ?? 0, "natural_height": natural, "resize_handles": handles.map(\.rawValue)]
        }

        store.registerNativeTool(name: "drag_editor_object", description: "Move a slide object or theme element by dragging it. Alignment guides and the grid pull it into line as they do for the pointer, and centers stop at the canvas edges. Grouped slide objects move together. Choose exactly one slide_id or theme_id.",
                                 inputs: CommandField.structure(targetFields + [
                                    CommandField("dx", "number", "Distance to drag horizontally, as a fraction of canvas width."),
                                    CommandField("dy", "number", "Distance to drag vertically, as a fraction of canvas height."),
                                    CommandField("constrain_axis", "boolean", "Keep the drag horizontal or vertical like holding Shift on Mac, using the direction with the greater distance in canvas pixels. Default false.", required: false),
                                    snapField, previewField
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("x", "number", "Resulting horizontal center from 0 to 1."),
                                    CommandField("y", "number", "Resulting vertical center from 0 to 1."),
                                    guidesField
                                 ])) { [weak store, self] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (slide, object, slideID, themeID) = try target(args, in: store)
            guard let dx = args["dx"] as? NSNumber, let dy = args["dy"] as? NSNumber else { throw StudioError("Choose a drag distance.") }
            let members = try slide.movableIndices([object.id], includeGroups: slideID != nil)
            let source = LinkedTextSource.editorSource(for: slide, in: store, isTheme: themeID != nil)
            let landing = placement(in: slide, object: object, members: members, dx: dx.doubleValue, dy: dy.doubleValue,
                                    snapping: args["snap"] as? Bool ?? true, constrainAxis: args["constrain_axis"] as? Bool ?? false, source: source)
            let x = object.x + landing.dx, y = object.y + landing.dy
            let result: JSONRecord = ["x": x, "y": y, "guides": landing.guides.map(\.record)]
            if args["preview_only"] as? Bool == true { return result }
            if let slideID {
                try store.perform("move_slide_objects", ["slide_id": slideID, "object_ids": [object.id], "dx": landing.dx, "dy": landing.dy])
            } else if let themeID {
                try store.perform("edit_theme_element", ["theme_id": themeID, "element_id": object.id, "x": x, "y": y])
            }
            return result
        }

        store.registerNativeTool(name: "resize_editor_object", description: "Resize a slide object or theme element by dragging a handle. Lines have two end handles. The opposite side or corner stays in place unless from_center is true. Resizing text vertically gives it a fixed height, including text set to fit its container to its contents. Choose exactly one slide_id or theme_id.",
                                 inputs: CommandField.structure(targetFields + [
                                    CommandField("handle", "string", "The handle to drag: a corner, or the middle of a side.", choices: CanvasHandle.allCases.map(\.rawValue)),
                                    CommandField("dx", "number", "Distance to drag the handle horizontally, as a fraction of canvas width."),
                                    CommandField("dy", "number", "Distance to drag the handle vertically, as a fraction of canvas height."),
                                    CommandField("keep_proportions", "boolean", "Keep the width and height in proportion, like holding Shift while dragging on Mac. Defaults to the object’s keep_proportions setting.", required: false),
                                    CommandField("from_center", "boolean", "Grow or shrink both opposite sides and keep the center in place, like holding Option while dragging on Mac. Default false.", required: false),
                                    snapField, previewField
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("x", "number", "Resulting horizontal center from 0 to 1."),
                                    CommandField("y", "number", "Resulting vertical center from 0 to 1."),
                                    CommandField("width", "number", "Resulting width as a fraction of canvas width."),
                                    CommandField("height", "number", "Stored height as a fraction of canvas height, when set.", required: false),
                                    CommandField("effective_height", "number", "Visible height before rotation as a fraction of canvas height, including wrapped text."),
                                    guidesField
                                 ])) { [weak store, self] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (slide, object, slideID, themeID) = try target(args, in: store)
            guard let handle = CanvasHandle(rawValue: args["handle"] as? String ?? ""),
                  let dx = args["dx"] as? NSNumber, let dy = args["dy"] as? NSNumber else { throw StudioError("Choose a handle and drag distance.") }
            guard !object.isLocked else { throw StudioError("This object is locked. Unlock it before resizing it.") }
            guard object.elementKind != .line || handle == .left || handle == .right else {
                throw StudioError("Choose the left or right end handle to resize a line.")
            }
            let change = CanvasResize(handle: handle, dx: dx.doubleValue * CanvasAlignment.width, dy: dy.doubleValue * CanvasAlignment.height,
                                      proportional: args["keep_proportions"] as? Bool ?? object.styling.flag("keep_proportions"),
                                      fromCenter: args["from_center"] as? Bool ?? false)
            let source = LinkedTextSource.editorSource(for: slide, in: store, isTheme: themeID != nil)
            let (next, guides) = resized(object, in: slide, change, snapping: args["snap"] as? Bool ?? true, source: source)
            var fields: JSONRecord = ["x": next.x, "y": next.y, "width": next.boxWidth]
            if let height = next.height { fields["height"] = height }
            let drawnHeight = naturalHeight(of: next, in: slide.id, source: source)
            var result = fields
            result["effective_height"] = next.canvasSize(drawnHeight: drawnHeight).height / CanvasAlignment.height
            result["guides"] = guides.map(\.record)
            if args["preview_only"] as? Bool == true { return result }
            if next.styling.choice("scaling", TextScaling.none) != object.styling.choice("scaling", TextScaling.none) {
                fields["scaling"] = next.styling.choice("scaling", TextScaling.none).rawValue
            }
            if slideID != nil {
                try store.perform("edit_slide_object", fields.merging(["object_id": object.id]) { _, new in new })
            } else if let themeID {
                try store.perform("edit_theme_element", fields.merging(["theme_id": themeID, "element_id": object.id]) { _, new in new })
            }
            return result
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

/// Alignment guides drawn over a canvas of the given size while an object is dragged or resized.
struct EditorCanvasGuides: View {
    let guides: [CanvasGuide]
    let stage: CGSize

    var body: some View {
        let color = Desk.guide
        Canvas { context, size in
            let sx = size.width / CanvasAlignment.width, sy = size.height / CanvasAlignment.height
            var path = Path()
            for guide in guides {
                // Lines on the slide's own edges sit just inside so they are not clipped away.
                switch guide.orientation {
                case .vertical:
                    let x = min(size.width - 0.5, max(0.5, guide.position * sx))
                    path.move(to: CGPoint(x: x, y: guide.start * sy))
                    path.addLine(to: CGPoint(x: x, y: guide.end * sy))
                case .horizontal:
                    let y = min(size.height - 0.5, max(0.5, guide.position * sy))
                    path.move(to: CGPoint(x: guide.start * sx, y: y))
                    path.addLine(to: CGPoint(x: guide.end * sx, y: y))
                }
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
        .frame(width: stage.width, height: stage.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
