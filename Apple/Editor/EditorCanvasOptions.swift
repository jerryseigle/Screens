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
    /// Pixel rulers along the top and left of the canvas, like ProPresenter's.
    @Published private(set) var showsRulers: Bool
    /// Equal-gap and matching-size guides, like ProPresenter's relative spacing and sizing guides.
    @Published private(set) var spacingGuides: Bool
    @Published private(set) var sizeGuides: Bool
    /// Guide lines placed from the rulers: slide guides in the slide editor and theme guides in the theme editor.
    @Published private(set) var showsSlideGuides: Bool
    @Published private(set) var showsThemeGuides: Bool
    /// Canvas zoom in percent, where 100 shows one canvas pixel per point. Nil fits the whole slide in the editor.
    @Published private(set) var zoom: Double?
    /// The current viewport fit, including while an explicit zoom is active.
    private var fittedZoom = 50.0
    static let zoomSteps: [Double] = [10, 25, 33, 50, 67, 75, 100, 125, 150, 200, 300, 400]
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
        showsRulers = defaults.object(forKey: "studio.editor.rulers") as? Bool ?? true
        spacingGuides = defaults.object(forKey: "studio.editor.spacing_guides") as? Bool ?? true
        sizeGuides = defaults.object(forKey: "studio.editor.size_guides") as? Bool ?? true
        showsSlideGuides = defaults.object(forKey: "studio.editor.slide_guides") as? Bool ?? true
        showsThemeGuides = defaults.object(forKey: "studio.editor.theme_guides") as? Bool ?? true
    }

    /// The placed guides that show and pull objects on a slide's presentation or on a theme layout.
    func placedGuides(slideID: String?, themeID: String?, in store: StudioStore) -> [PlacedGuide] {
        if let themeID { return showsThemeGuides ? store.presentationThemes.first { $0.id == themeID }?.guides ?? [] : [] }
        if let slideID { return showsSlideGuides ? store.service.items.first { $0.slides.contains { $0.id == slideID } }?.guides ?? [] : [] }
        return []
    }

    func recordFittedZoom(_ percent: Double) { fittedZoom = percent }

    /// The next zoom step in or out from what the editor shows now.
    func steppedZoom(in direction: String) -> Double {
        let current = zoom ?? fittedZoom
        if direction == "in" { return Self.zoomSteps.first { $0 > current + 0.5 } ?? Self.zoomSteps.last! }
        return Self.zoomSteps.last { $0 < current - 0.5 } ?? Self.zoomSteps.first!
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
    func guideOptions(snapping: Bool = true, placed: [PlacedGuide] = []) -> CanvasGuideOptions {
        guard snapping else { return .free }
        return CanvasGuideOptions(centers: showsGuides && centerGuides, edges: showsGuides && edgeGuides, gridSpacing: snaps ? gridSize : nil,
                                  spacing: showsGuides && spacingGuides, sizing: showsGuides && sizeGuides, placed: placed)
    }

    /// The nearest grid line or canvas center within reach, as a fraction of the slide.
    func snapped(_ value: Double, along length: Double) -> Double {
        guard snaps else { return value }
        return CanvasAlignment.gridPosition(value, along: length, spacing: gridSize) ?? value
    }

    func placement(in slide: StudioSlide, object: SlideObject, members: [Int], dx: Double, dy: Double,
                   snapping: Bool = true, constrainAxis: Bool = false, source: LinkedTextSource = LinkedTextSource(),
                   placed: [PlacedGuide] = []) -> CanvasPlacement {
        let options = guideOptions(snapping: snapping, placed: placed)
        return slide.placement(moving: members, primary: object, dx: dx, dy: dy, options: options,
                               drawnHeights: options.usesGuides ? resolvedHeights(in: slide, source: source) : [:], constrainAxis: constrainAxis)
    }

    func resized(_ object: SlideObject, in slide: StudioSlide, _ change: CanvasResize, snapping: Bool = true,
                 source: LinkedTextSource = LinkedTextSource(), placed: [PlacedGuide] = []) -> (object: SlideObject, guides: [CanvasGuide]) {
        let options = guideOptions(snapping: snapping, placed: placed)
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
            CommandField("grid_size", "number", "Grid spacing in pixels on the 1920 × 1080 canvas.", required: false, min: 10, max: 540),
            CommandField("show_rulers", "boolean", "Show pixel rulers along the top and left of the canvas.", required: false),
            CommandField("spacing_guides", "boolean", "When show_guides is on, show and snap to equal gaps between neighboring objects while one moves.", required: false),
            CommandField("size_guides", "boolean", "When show_guides is on, show and snap to another object's width or height while one is resized.", required: false),
            CommandField("show_slide_guides", "boolean", "Show the guide lines placed on a presentation in the slide editor, and snap to them.", required: false),
            CommandField("show_theme_guides", "boolean", "Show the guide lines placed on a theme layout in the theme editor, and snap to them.", required: false),
            CommandField("zoom", "number", "Zoom the canvas to this percent, where 100 is actual size: one canvas pixel per point. A zoomed canvas scrolls.", required: false, min: 10, max: 400),
            CommandField("zoom_fit", "boolean", "True fits the whole slide in the editor, like Fit Slide, even when zoom is also given. False keeps the zoom the canvas shows.", required: false),
            CommandField("zoom_step", "string", "Step the zoom in or out to the next of 10, 25, 33, 50, 67, 75, 100, 125, 150, 200, 300 and 400 percent, like the zoom buttons.", required: false, choices: ["in", "out"])
        ]
        let result = CommandField.structure(fields.filter { $0.name != "zoom_step" }.map { field in
            field.name == "zoom"
                ? CommandField("zoom", "number", "The zoom the canvas is showing, in percent. When zoom_fit is true it is the fitted zoom.")
                : CommandField(field.name, schema: field.schema)
        })
        let state = { [self] () -> JSONRecord in
            ["show_grid": showsGrid, "snap": snaps, "show_guides": showsGuides, "center_guides": centerGuides, "edge_guides": edgeGuides, "grid_size": gridSize,
             "show_rulers": showsRulers, "spacing_guides": spacingGuides, "size_guides": sizeGuides,
             "show_slide_guides": showsSlideGuides, "show_theme_guides": showsThemeGuides, "zoom_fit": zoom == nil, "zoom": ((zoom ?? fittedZoom) * 10).rounded() / 10]
        }
        store.registerNativeTool(name: "get_editor_canvas", description: "Read the grid, snapping, alignment guide, ruler and zoom settings of the slide and theme editors.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "set_editor_canvas", description: "Change the grid, snapping, alignment guide, ruler and zoom settings of the slide and theme editors, like the canvas controls and the Edit menu. Omitted settings are kept.",
                                 inputs: CommandField.structure(fields), outputSchema: result) { [self] args in
            guard args["zoom_step"] == nil || (args["zoom"] == nil && args["zoom_fit"] == nil) else {
                throw StudioError("Step the zoom on its own, without zoom or zoom_fit.")
            }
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
            if let value = args["show_rulers"] as? Bool { showsRulers = value; defaults.set(value, forKey: "studio.editor.rulers") }
            if let value = args["spacing_guides"] as? Bool { spacingGuides = value; defaults.set(value, forKey: "studio.editor.spacing_guides") }
            if let value = args["size_guides"] as? Bool { sizeGuides = value; defaults.set(value, forKey: "studio.editor.size_guides") }
            if let value = args["show_slide_guides"] as? Bool { showsSlideGuides = value; defaults.set(value, forKey: "studio.editor.slide_guides") }
            if let value = args["show_theme_guides"] as? Bool { showsThemeGuides = value; defaults.set(value, forKey: "studio.editor.theme_guides") }
            // zoom_fit true wins over a zoom, so the settings read by get_editor_canvas can be sent back unchanged.
            if let value = args["zoom"] as? NSNumber { zoom = value.doubleValue }
            if let fit = args["zoom_fit"] as? Bool {
                if fit { zoom = nil } else if zoom == nil { zoom = min(400, max(10, fittedZoom)) }
            }
            if let direction = args["zoom_step"] as? String {
                zoom = steppedZoom(in: direction)
            }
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
        func canvasTarget(_ args: JSONRecord, in store: StudioStore) throws -> (StudioSlide, String?, String?) {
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
                CanvasAlignment.pinned = theme.canvasSize
            default: throw StudioError("Choose exactly one slide or theme layout.")
            }
            if slideID != nil { CanvasAlignment.pinned = .standard }
            return (slide, slideID, themeID)
        }

        func target(_ args: JSONRecord, in store: StudioStore) throws -> (slide: StudioSlide, object: SlideObject, slideID: String?, themeID: String?) {
            let (slide, slideID, themeID) = try canvasTarget(args, in: store)
            guard let id = args["object_id"] as? String, let object = slide.objects.first(where: { $0.id == id }) else {
                throw StudioError("Choose an object on this slide or layout.")
            }
            return (slide, object, slideID, themeID)
        }

        store.registerNativeTool(name: "edit_path_point", description: "Edit one point on a drawn path on a slide or theme layout. Move an anchor with its handles, drag a curve handle with its opposite mirrored, make a corner or curve, or add or delete a point. The returned box and points reflect the fitted shape.",
                                 inputs: CommandField.structure(targetFields + [
                                    CommandField("index", "integer", "Zero-based point index in path_points.", min: 0, max: Double(PathPoint.maximumCount - 1)),
                                    CommandField("action", "string", "Action from the path point handles and their menu.", choices: PathPointEdit.Action.allCases.map(\.rawValue)),
                                    CommandField("dx", "number", "Horizontal drag as a fraction of the original path box width. Required for move actions.", required: false),
                                    CommandField("dy", "number", "Vertical drag as a fraction of the original path box height. Required for move actions.", required: false),
                                    previewField
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("path_points", schema: PathPoint.field.schema),
                                    CommandField("x", "number", "Fitted box center as a fraction of slide width."),
                                    CommandField("y", "number", "Fitted box center as a fraction of slide height."),
                                    CommandField("width", "number", "Fitted width as a fraction of slide width."),
                                    CommandField("height", "number", "Fitted height as a fraction of slide height.")
                                 ])) { [weak store] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (_, object, _, themeID) = try target(args, in: store)
            let values = CommandValues(raw: args)
            guard let action = PathPointEdit.Action(rawValue: values.string("action")),
                  action.moves == (args["dx"] != nil), action.moves == (args["dy"] != nil) else {
                throw StudioError("Give dx and dy together only when moving a point or handle.")
            }
            let change = PathPointEdit.Change(index: values.integer("index", default: 0), action: action,
                                              dx: values.number("dx", default: 0), dy: values.number("dy", default: 0))
            let fields: JSONRecord = ["path_points": try change.points(for: object).map(\.record)]
            var fitted = object
            try fitted.applyEditorValues(CommandValues(raw: fields))
            try StudioValidation.object(fitted)
            if !values.flag("preview_only") {
                if let themeID {
                    try store.perform("edit_theme_element", fields.merging(["theme_id": themeID, "element_id": object.id]) { _, new in new })
                } else {
                    try store.perform("edit_slide_object", fields.merging(["object_id": object.id]) { _, new in new })
                }
            }
            return ["path_points": (fitted.pathPoints ?? []).map(\.record), "x": fitted.x, "y": fitted.y,
                    "width": fitted.boxWidth, "height": fitted.boxHeight]
        }

        store.registerNativeTool(name: "select_editor_region", description: "Select every visible object touched by a rectangular marquee on the selected draft slide or a theme layout. Coordinates are canvas pixels on the artboard: 1920 by 1080 for slides, or a stage layout's own size. The first matching object becomes the primary selection.",
                                 inputs: CommandField.structure(Array(targetFields.prefix(2)) + [
                                    CommandField("x", "number", "Left edge in canvas pixels."), CommandField("y", "number", "Top edge in canvas pixels."),
                                    CommandField("width", "number", "Rectangle width in canvas pixels.", min: 0), CommandField("height", "number", "Rectangle height in canvas pixels.", min: 0),
                                    CommandField("preview_only", "boolean", "Return matching objects without changing the selection.", required: false)
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("object_ids", "array", "Matching objects in canvas order.", items: ["type": "string"])
                                 ])) { [weak store, self] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (slide, slideID, themeID) = try canvasTarget(args, in: store)
            let values = CommandValues(raw: args)
            let rect = CGRect(x: values.number("x", default: 0), y: values.number("y", default: 0),
                              width: values.number("width", default: 0), height: values.number("height", default: 0))
            let source = LinkedTextSource.editorSource(for: slide, in: store, isTheme: themeID != nil)
            let ids = slide.objects.filter { object in
                guard object.hidden != true else { return false }
                let box = object.canvasBounds(drawnHeight: naturalHeight(of: object, in: slide.id, source: source))
                return CGRect(x: box.minX, y: box.minY, width: box.maxX - box.minX, height: box.maxY - box.minY).intersects(rect)
            }.map(\.id)
            if !values.flag("preview_only") {
                if let slideID {
                    try store.perform("set_slide_editor", ["slide_id": slideID, "object_ids": ids, "object_id": ids.first ?? ""])
                } else if let themeID {
                    var selection: JSONRecord = ["theme_id": themeID, "element_ids": ids]
                    selection["primary_element_id"] = ids.first
                    try store.perform("set_theme_editor_selection", selection)
                }
            }
            return ["object_ids": ids]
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
                                    CommandField("ruler_bounds", schema: CommandField.structure([
                                        CommandField("left", "number", "Left ruler extent in canvas pixels."), CommandField("right", "number", "Right ruler extent in canvas pixels."),
                                        CommandField("top", "number", "Top ruler extent in canvas pixels."), CommandField("bottom", "number", "Bottom ruler extent in canvas pixels.")
                                    ])),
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
            let bounds = object.canvasBounds(drawnHeight: height)
            let rulerBounds = ["left": bounds.minX, "top": bounds.minY, "right": bounds.maxX, "bottom": bounds.maxY]
            return ["x": object.x, "y": object.y, "width": size.width / CanvasAlignment.width, "height": size.height / CanvasAlignment.height,
                    "angle": object.angle ?? 0, "natural_height": natural, "resize_handles": handles.map(\.rawValue), "ruler_bounds": rulerBounds]
        }

        store.registerNativeTool(name: "drag_editor_object", description: "Move a slide object or theme element by dragging it. Alignment guides and the grid pull it into line as they do for the pointer, and centers stop at the canvas edges. Grouped objects move together. Choose exactly one slide_id or theme_id.",
                                 inputs: CommandField.structure(targetFields + [
                                    CommandField("dx", "number", "Distance to drag horizontally, as a fraction of canvas width."),
                                    CommandField("dy", "number", "Distance to drag vertically, as a fraction of canvas height."),
                                    CommandField("constrain_axis", "boolean", "Keep the drag horizontal or vertical like holding Shift on Mac, using the direction with the greater distance in canvas pixels. Default false.", required: false),
                                    CommandField("object_ids", "array", "Other objects that move with it, like dragging one object of a multiple selection. object_id is the one the guides follow.", required: false, items: ["type": "string"]),
                                    CommandField("copy", "boolean", "Leave the objects where they are and put copies where the drag ends, like holding Option while dragging. The copies are selected. Default false.", required: false),
                                    snapField, previewField
                                 ]), outputSchema: CommandField.structure([
                                    CommandField("x", "number", "Resulting horizontal center from 0 to 1."),
                                    CommandField("y", "number", "Resulting vertical center from 0 to 1."),
                                    CommandField("copied_ids", "array", "The copies made with copy.", required: false, items: ["type": "string"]),
                                    guidesField
                                 ])) { [weak store, self] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (slide, object, slideID, themeID) = try target(args, in: store)
            guard let dx = args["dx"] as? NSNumber, let dy = args["dy"] as? NSNumber else { throw StudioError("Choose a drag distance.") }
            let companions = args["object_ids"] as? [String] ?? []
            guard Set(companions).isSubset(of: Set(slide.objects.map(\.id))) else { throw StudioError("Choose objects on this slide or layout.") }
            let moved = [object.id] + companions.filter { $0 != object.id }
            let members = try slide.movableIndices(moved, includeGroups: true)
            let source = LinkedTextSource.editorSource(for: slide, in: store, isTheme: themeID != nil)
            let landing = placement(in: slide, object: object, members: members, dx: dx.doubleValue, dy: dy.doubleValue,
                                    snapping: args["snap"] as? Bool ?? true, constrainAxis: args["constrain_axis"] as? Bool ?? false, source: source,
                                    placed: placedGuides(slideID: slideID, themeID: themeID, in: store))
            let x = object.x + landing.dx, y = object.y + landing.dy
            var result: JSONRecord = ["x": x, "y": y, "guides": landing.guides.map(\.record)]
            if args["preview_only"] as? Bool == true { return result }
            if args["copy"] as? Bool == true {
                var canvas: JSONRecord = [:]
                canvas["slide_id"] = slideID
                canvas["theme_id"] = themeID
                let made = try store.perform("duplicate_editor_objects", canvas.merging(["object_ids": moved, "dx": landing.dx, "dy": landing.dy]) { _, new in new })
                let ids = made["object_ids"] as? [String] ?? []
                try EditorObjects.selectIfOpen(ids, on: canvas, in: store)
                result["copied_ids"] = ids
                return result
            }
            if let slideID {
                try store.perform("move_slide_objects", ["slide_id": slideID, "object_ids": moved, "dx": landing.dx, "dy": landing.dy])
            } else if let themeID {
                try store.perform("move_theme_elements", ["theme_id": themeID, "element_ids": moved, "dx": landing.dx, "dy": landing.dy])
            }
            return result
        }

        store.registerNativeTool(name: "arrange_editor_object", description: "Change where an object sits in the stacking order, like Arrange in the Edit menu: bring it to the front, bring it forward one, send it backward one, or send it to the back. Choose exactly one slide_id or theme_id.",
                                 inputs: CommandField.structure(targetFields + [
                                    CommandField("order", "string", "Where to move the object in the stack.", choices: ["front", "forward", "backward", "back"])
                                 ]), outputSchema: PresentationCommands.ack) { [weak store] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let (slide, object, slideID, themeID) = try target(args, in: store)
            let stack = slide.objects.sorted { $0.z < $1.z }.map(\.id)
            guard let position = stack.firstIndex(of: object.id) else { throw StudioError("Choose an object on this slide or layout.") }
            let destination: Int
            switch args["order"] as? String {
            case "front": destination = stack.count - 1
            case "forward": destination = min(stack.count - 1, position + 1)
            case "backward": destination = max(0, position - 1)
            case "back": destination = 0
            default: throw StudioError("Choose front, forward, backward or back.")
            }
            guard destination != position else { return ["ok": true] }
            if slideID != nil {
                try store.perform("reorder_slide_object", ["object_id": object.id, "to_index": destination])
            } else if let themeID {
                try store.perform("reorder_theme_element", ["theme_id": themeID, "element_id": object.id, "to_index": destination])
            }
            return ["ok": true]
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
            let (next, guides) = resized(object, in: slide, change, snapping: args["snap"] as? Bool ?? true, source: source,
                                         placed: placedGuides(slideID: slideID, themeID: themeID, in: store))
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
            let step = max(4, size.width * gridSize / CanvasAlignment.width)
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
        Canvas { context, size in
            let sx = size.width / CanvasAlignment.width, sy = size.height / CanvasAlignment.height
            // Spacing and size indicators get end marks so a gap or width reads as a measurement.
            var measures = Path()
            for guide in guides where guide.kind == .spacing || guide.kind == .size {
                switch guide.orientation {
                case .vertical:
                    let x = guide.position * sx
                    measures.move(to: CGPoint(x: x, y: guide.start * sy)); measures.addLine(to: CGPoint(x: x, y: guide.end * sy))
                    for end in [guide.start, guide.end] { measures.move(to: CGPoint(x: x - 4, y: end * sy)); measures.addLine(to: CGPoint(x: x + 4, y: end * sy)) }
                case .horizontal:
                    let y = guide.position * sy
                    measures.move(to: CGPoint(x: guide.start * sx, y: y)); measures.addLine(to: CGPoint(x: guide.end * sx, y: y))
                    for end in [guide.start, guide.end] { measures.move(to: CGPoint(x: end * sx, y: y - 4)); measures.addLine(to: CGPoint(x: end * sx, y: y + 4)) }
                }
            }
            context.stroke(measures, with: .color(Desk.spacingGuide), lineWidth: 1.5)
            var path = Path()
            for guide in guides where guide.kind == .alignment || guide.kind == .placed {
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
            context.stroke(path, with: .color(Desk.guide), lineWidth: 1)
        }
        .frame(width: stage.width, height: stage.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
