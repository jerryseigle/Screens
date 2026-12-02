import SwiftUI

/// The pen tool, like ProPresenter's path tool. Click the canvas to place corner points, drag to pull out a curve,
/// and click the first point to close the shape. A finished drawing becomes a path object through
/// insert_slide_object or add_theme_element, so a chatbot drawing with these commands gets the same result.
/// A path's points can be edited later by double-clicking it.
@MainActor
final class PenTool: ObservableObject {
    static let shared = PenTool()
    @Published private(set) var active = false
    /// Points placed so far, as fractions of the slide.
    @Published private(set) var draft: [PathPoint] = []
    /// A path object whose points are showing for editing.
    @Published private(set) var editingPathID: String?

    private enum Target: Equatable {
        case slide(String), theme(String)
    }
    private var draftTarget: Target?

    private func currentTarget(in store: StudioStore) throws -> Target {
        if DeskNavigation.shared.destination == .themes {
            guard let theme = store.selectedPresentationTheme else { throw StudioError("Open a theme layout first.") }
            return .theme(theme.id)
        }
        guard let slide = store.selectedSlide else { throw StudioError("Select a slide to draw on first.") }
        return .slide(slide.id)
    }

    private func start(in store: StudioStore) throws {
        let target = try currentTarget(in: store)
        if case .slide = target, DeskNavigation.shared.destination != .edit {
            try store.perform("open_workspace_view", ["view": "edit"])
        }
        if active && draftTarget == target { return }
        draftTarget = target
        active = true
        draft = []
        editingPathID = nil
    }

    func cancel() {
        draftTarget = nil
        active = false
        draft = []
    }

    /// Adds a point. A handle makes it a curve point, with the incoming handle mirrored.
    func add(x: Double, y: Double, outX: Double? = nil, outY: Double? = nil) {
        var point = PathPoint(x: x, y: y)
        if let outX, let outY {
            point.outX = outX; point.outY = outY
            point.inX = 2 * x - outX; point.inY = 2 * y - outY
        }
        draft.append(point)
    }

    func removeLast() {
        if !draft.isEmpty { draft.removeLast() }
    }

    func editPoints(of id: String?) {
        if id != nil { cancel() }
        editingPathID = id
    }

    /// Turns the drawing into a path object on the slide or theme layout being edited and returns its ID.
    @discardableResult
    func finish(closed: Bool, in store: StudioStore) throws -> String {
        guard active else { throw StudioError("Turn on the pen tool first.") }
        guard draft.count >= 2 else { throw StudioError("Place at least two points before finishing the shape.") }
        guard let target = draftTarget, try target == currentTarget(in: store) else { throw StudioError("Return to the slide or layout where you started drawing.") }
        // Points in slide fractions over a full-slide box; the command fits the box around them.
        var fields: JSONRecord = ["kind": "path", "x": 0.5, "y": 0.5, "width": 1.0, "height": 1.0,
                                  "path_points": draft.map(\.record)]
        if !closed { fields["path_open"] = true }
        let id: String
        switch target {
        case .theme(let themeID):
            fields["theme_id"] = themeID
            id = try store.perform("add_theme_element", fields)["element_id"] as? String ?? ""
        case .slide(let slideID):
            fields["slide_id"] = slideID
            id = try store.perform("insert_slide_object", fields)["object_id"] as? String ?? ""
            _ = try? store.perform("set_slide_editor", ["slide_id": slideID, "object_id": id])
        }
        cancel()
        return id
    }

    func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("active", "boolean", "The pen tool is drawing a new shape."),
            CommandField("points", "array", "Points placed so far, as fractions of the slide.", items: PathPoint.field.schema["items"] as? JSONRecord ?? [:]),
            CommandField("slide_id", "string", "Slide where this drawing was started.", required: false),
            CommandField("theme_id", "string", "Theme layout where this drawing was started.", required: false),
            CommandField("can_undo_point", "boolean", "Whether the last point can be removed."),
            CommandField("can_finish", "boolean", "Whether the drawing can be finished as an open path."),
            CommandField("can_close", "boolean", "Whether the drawing can be closed."),
            CommandField("editing_object_id", "string", "Path object whose points are showing for editing.", required: false)
        ])
        let report = { [self] () -> JSONRecord in
            var result: JSONRecord = ["active": active, "points": draft.map(\.record)]
            switch draftTarget {
            case .slide(let id): result["slide_id"] = id
            case .theme(let id): result["theme_id"] = id
            case nil: break
            }
            result["can_undo_point"] = active && !draft.isEmpty
            result["can_finish"] = active && draft.count >= 2
            result["can_close"] = active && draft.count >= 2
            result["editing_object_id"] = editingPathID
            return result
        }
        store.registerNativeTool(name: "get_pen_tool", description: "Read whether the pen tool is drawing, the points placed so far, and which path's points are being edited.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { _ in report() }
        store.registerNativeTool(name: "set_pen_tool", description: "Turn the pen tool on to draw a new shape on the slide or theme layout being edited, like the Pen button in the editor's add bar, or off to discard the drawing.",
                                 inputs: CommandField.structure([CommandField("active", "boolean", "Draw with the pen tool.")]), outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            if args["active"] as? Bool == true { try start(in: store) } else { cancel() }
            return report()
        }
        let coordinate = { (name: String, summary: String, required: Bool) in
            CommandField(name, "number", summary, required: required, min: 0, max: 1)
        }
        store.registerNativeTool(name: "add_pen_point", description: "Place the pen tool's next point, as clicking the canvas does. Give a handle, as dragging does, to make a curve point; the incoming handle mirrors it.",
                                 inputs: CommandField.structure([
                                    coordinate("x", "Horizontal position, 0 left to 1 right of the slide.", true),
                                    coordinate("y", "Vertical position, 0 top to 1 bottom of the slide.", true),
                                    coordinate("out_x", "Horizontal position of the curve handle leaving this point.", false),
                                    coordinate("out_y", "Vertical position of the curve handle leaving this point.", false)
                                 ]), outputSchema: state) { [self] args in
            guard active else { throw StudioError("Turn on the pen tool first.") }
            guard draft.count < PathPoint.maximumCount else { throw StudioError("A path holds at most \(PathPoint.maximumCount) points.") }
            let outX = (args["out_x"] as? NSNumber)?.doubleValue, outY = (args["out_y"] as? NSNumber)?.doubleValue
            guard (outX == nil) == (outY == nil) else { throw StudioError("Give the curve handle both out_x and out_y.") }
            add(x: (args["x"] as? NSNumber)?.doubleValue ?? 0, y: (args["y"] as? NSNumber)?.doubleValue ?? 0, outX: outX, outY: outY)
            return report()
        }
        store.registerNativeTool(name: "remove_last_pen_point", description: "Remove the pen tool's most recent point, like Undo Point in the pen bar.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            guard active else { throw StudioError("Turn on the pen tool first.") }
            guard !draft.isEmpty else { throw StudioError("Place a point before undoing it.") }
            removeLast()
            return report()
        }
        store.registerNativeTool(name: "finish_pen_path", description: "Finish the pen tool's drawing as a path object, like Close Shape or Finish in the pen bar. A closed shape is filled; an open one is only an outline.",
                                 inputs: CommandField.structure([CommandField("closed", "boolean", "Join the last point to the first and fill the shape.")]),
                                 outputSchema: CommandField.structure([CommandField("object_id", "string", "The new path object.")])) { [self, weak store] args in
            guard let store else { throw StudioError("Open the editor first.") }
            return ["object_id": try finish(closed: args["closed"] as? Bool ?? true, in: store)]
        }
        store.registerNativeTool(name: "set_path_point_editing", description: "Show a path object's points for editing, like double-clicking it, or hide them with an empty object_id. Change one point or handle with edit_path_point.",
                                 inputs: CommandField.structure([CommandField("object_id", "string", "Path object on the slide or theme layout being edited. An empty string stops editing.")]),
                                 outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("The editor is unavailable.") }
            let id = args["object_id"] as? String ?? ""
            if !id.isEmpty {
                let target = try currentTarget(in: store)
                let object: SlideObject?
                switch target {
                case .slide: object = store.selectedSlide?.objects.first { $0.id == id }
                case .theme: object = store.selectedPresentationTheme?.elements.first { $0.id == id }
                }
                guard let object, object.elementKind == .path, !object.isLocked, object.hidden != true else {
                    throw StudioError("Choose a visible, unlocked path on this slide or layout.")
                }
                switch target {
                case .slide(let slideID): try store.perform("set_slide_editor", ["slide_id": slideID, "object_id": id])
                case .theme(let themeID): try store.perform("select_presentation_theme", ["theme_id": themeID, "element_id": id])
                }
            }
            editPoints(of: id.isEmpty ? nil : id)
            return report()
        }
    }
}

/// Point edits a path offers on each point's menu. Each returns the whole new list for path_points.
enum PathPointEdit {
    enum Action: String, CaseIterable {
        case moveAnchor = "move_anchor", moveIncoming = "move_incoming", moveOutgoing = "move_outgoing"
        case makeCorner = "make_corner", makeCurve = "make_curve", insertAfter = "insert_after", delete

        var moves: Bool { self == .moveAnchor || self == .moveIncoming || self == .moveOutgoing }
    }

    struct Change {
        let index: Int
        let action: Action
        var dx: Double = 0
        var dy: Double = 0

        var arguments: JSONRecord {
            var args: JSONRecord = ["index": index, "action": action.rawValue]
            if action.moves { args["dx"] = dx; args["dy"] = dy }
            return args
        }

        func points(for object: SlideObject) throws -> [PathPoint] {
            guard object.elementKind == .path, let points = object.pathPoints, points.indices.contains(index) else {
                throw StudioError("Choose an existing point on a path object.")
            }
            guard !object.isLocked else { throw StudioError("Unlock this path before changing its points.") }
            var result = points
            var point = points[index]
            switch action {
            case .makeCorner: return corner(points, at: index)
            case .makeCurve: return curve(points, at: index, closed: !object.isOpenPath)
            case .insertAfter:
                guard let added = insert(points, after: index) else { throw StudioError("This path already has the maximum number of points.") }
                return added
            case .delete:
                guard let remaining = delete(points, at: index) else { throw StudioError("A path needs at least two points.") }
                return remaining
            case .moveAnchor:
                point.x += dx; point.y += dy
                point.inX = point.inX.map { $0 + dx }; point.inY = point.inY.map { $0 + dy }
                point.outX = point.outX.map { $0 + dx }; point.outY = point.outY.map { $0 + dy }
            case .moveIncoming:
                guard let x = point.inX, let y = point.inY else { throw StudioError("This point has no incoming handle.") }
                point.inX = x + dx; point.inY = y + dy
                if point.outX != nil { point.outX = 2 * point.x - (x + dx); point.outY = 2 * point.y - (y + dy) }
            case .moveOutgoing:
                guard let x = point.outX, let y = point.outY else { throw StudioError("This point has no outgoing handle.") }
                point.outX = x + dx; point.outY = y + dy
                if point.inX != nil { point.inX = 2 * point.x - (x + dx); point.inY = 2 * point.y - (y + dy) }
            }
            result[index] = point
            return result
        }
    }

    static func corner(_ points: [PathPoint], at index: Int) -> [PathPoint] {
        var result = points
        result[index].inX = nil; result[index].inY = nil; result[index].outX = nil; result[index].outY = nil
        return result
    }

    /// Smooth handles along the line between the neighboring points.
    static func curve(_ points: [PathPoint], at index: Int, closed: Bool) -> [PathPoint] {
        var result = points
        let count = points.count
        let previous = index > 0 ? points[index - 1] : (closed ? points[count - 1] : points[index])
        let next = index < count - 1 ? points[index + 1] : (closed ? points[0] : points[index])
        let dx = (next.x - previous.x) / 4, dy = (next.y - previous.y) / 4
        result[index].inX = points[index].x - dx; result[index].inY = points[index].y - dy
        result[index].outX = points[index].x + dx; result[index].outY = points[index].y + dy
        return result
    }

    static func delete(_ points: [PathPoint], at index: Int) -> [PathPoint]? {
        guard points.count > 2 else { return nil }
        var result = points
        result.remove(at: index)
        return result
    }

    /// A new corner point halfway along the segment after this point.
    static func insert(_ points: [PathPoint], after index: Int) -> [PathPoint]? {
        guard points.count < PathPoint.maximumCount else { return nil }
        let from = points[index], to = points[(index + 1) % points.count]
        let c1x = from.outX ?? from.x, c1y = from.outY ?? from.y, c2x = to.inX ?? to.x, c2y = to.inY ?? to.y
        var result = points
        result.insert(PathPoint(x: (from.x + 3 * c1x + 3 * c2x + to.x) / 8, y: (from.y + 3 * c1y + 3 * c2y + to.y) / 8), at: index + 1)
        return result
    }
}

/// The drawing in progress and the bar of pen actions above the canvas.
struct PenCanvasLayer: View {
    let stage: CGSize
    @ObservedObject var pen = PenTool.shared
    @State private var dragging: (start: CGPoint, current: CGPoint)?

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("editable-slide"))
                    .onChanged { dragging = ($0.startLocation, $0.location) }
                    .onEnded { value in
                        dragging = nil
                        place(start: value.startLocation, end: value.location)
                    })
            draftDrawing.allowsHitTesting(false)
            penBar.padding(.top, 8)
        }
        .frame(width: stage.width, height: stage.height)
    }

    private func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * stage.width, y: y * stage.height) }

    private func place(start: CGPoint, end: CGPoint) {
        let store = ScreensSession.store
        if pen.draft.count >= 2, let first = pen.draft.first, hypot(start.x - point(first.x, first.y).x, start.y - point(first.x, first.y).y) < 10 {
            perform { try store.perform("finish_pen_path", ["closed": true]) }
            return
        }
        var args: JSONRecord = ["x": min(1, max(0, start.x / stage.width)), "y": min(1, max(0, start.y / stage.height))]
        if hypot(end.x - start.x, end.y - start.y) > 3 {
            args["out_x"] = min(1, max(0, end.x / stage.width))
            args["out_y"] = min(1, max(0, end.y / stage.height))
        }
        perform { try store.perform("add_pen_point", args) }
    }

    private func perform(_ action: () throws -> JSONRecord) {
        do { _ = try action() } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private var draftDrawing: some View {
        let points = pen.draft
        return ZStack {
            DrawnPath(points: points, closed: false)
                .stroke(Desk.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                .frame(width: stage.width, height: stage.height)
            if let dragging {
                Path { path in
                    path.move(to: CGPoint(x: 2 * dragging.start.x - dragging.current.x, y: 2 * dragging.start.y - dragging.current.y))
                    path.addLine(to: dragging.current)
                }.stroke(Desk.accent.opacity(0.7), lineWidth: 1)
            }
            ForEach(points.indices, id: \.self) { index in
                let first = index == 0 && points.count >= 2
                Rectangle().fill(.white).overlay { Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5) }
                    .frame(width: first ? 11 : 8, height: first ? 11 : 8)
                    .position(point(points[index].x, points[index].y))
            }
        }
    }

    private var penBar: some View {
        HStack(spacing: 6) {
            Text(pen.draft.count < 2 ? "Click to add points. Drag to curve." : "Click the first point to close the shape.")
                .font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.primary).padding(.leading, 6)
            Button("Undo Point") { perform { try ScreensSession.store.perform("remove_last_pen_point") } }.disabled(pen.draft.isEmpty)
            Button("Close Shape") { perform { try ScreensSession.store.perform("finish_pen_path", ["closed": true]) } }.disabled(pen.draft.count < 2)
            Button("Finish") { perform { try ScreensSession.store.perform("finish_pen_path", ["closed": false]) } }.disabled(pen.draft.count < 2)
            Button("Cancel") { perform { try ScreensSession.store.perform("set_pen_tool", ["active": false]) } }
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(DeskControl())
        .padding(5).deskGlass(in: Capsule())
    }
}

/// A path's points and curve handles, shown inside its box while editing. Dragging previews the change and
/// finishing sends the whole new point list with the edit command.
struct PathPointHandles: View {
    /// The saved points. Every drag step is measured from these, so movement never compounds.
    let points: [PathPoint]
    /// The points as the drag in progress shows them.
    let shown: [PathPoint]
    let edit: (PathPointEdit.Change, Bool) -> Void

    var body: some View {
        GeometryReader { box in
            let size = box.size
            ZStack {
                ForEach(shown.indices, id: \.self) { index in
                    let point = shown[index]
                    if let inX = point.inX, let inY = point.inY { handleLine(point, inX, inY, size); knob(index, .moveIncoming, inX, inY, size) }
                    if let outX = point.outX, let outY = point.outY { handleLine(point, outX, outY, size); knob(index, .moveOutgoing, outX, outY, size) }
                }
                ForEach(shown.indices, id: \.self) { index in
                    knob(index, .moveAnchor, shown[index].x, shown[index].y, size)
                        .contextMenu {
                            Button { edit(.init(index: index, action: .makeCorner), true) } label: { MenuPictureLabel("Make Corner", systemImage: "triangle") }
                                .disabled(!points[index].isCurve)
                            Button { edit(.init(index: index, action: .makeCurve), true) } label: { MenuPictureLabel("Make Curve", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                            Button { edit(.init(index: index, action: .insertAfter), true) } label: { MenuPictureLabel("Add Point After", systemImage: "plus.circle") }
                                .disabled(points.count >= PathPoint.maximumCount)
                            Divider()
                            Button(role: .destructive) { edit(.init(index: index, action: .delete), true) } label: { MenuPictureLabel("Delete Point", systemImage: "trash") }
                                .disabled(points.count <= 2)
                        }
                }
            }
            .coordinateSpace(name: "path-box")
        }
    }

    private func handleLine(_ point: PathPoint, _ x: Double, _ y: Double, _ size: CGSize) -> some View {
        Path { path in
            path.move(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            path.addLine(to: CGPoint(x: x * size.width, y: y * size.height))
        }.stroke(Desk.accent.opacity(0.8), lineWidth: 1).allowsHitTesting(false)
    }

    private func knob(_ index: Int, _ part: PathPointEdit.Action, _ x: Double, _ y: Double, _ size: CGSize) -> some View {
        Group {
            if part == .moveAnchor {
                Rectangle().fill(.white).overlay { Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5) }.frame(width: 9, height: 9)
            } else {
                Circle().fill(Desk.accent).frame(width: 7, height: 7)
            }
        }
        .frame(width: 20, height: 20).contentShape(Rectangle())
        .position(x: x * size.width, y: y * size.height)
        // Measured in the box, which stays still while the preview moves the knob.
        .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("path-box"))
            .onChanged { drag(index, part, $0.translation, size, completed: false) }
            .onEnded { drag(index, part, $0.translation, size, completed: true) })
    }

    private func drag(_ index: Int, _ part: PathPointEdit.Action, _ delta: CGSize, _ size: CGSize, completed: Bool) {
        edit(.init(index: index, action: part, dx: delta.width / max(size.width, 1), dy: delta.height / max(size.height, 1)), completed)
    }
}

/// The add bar's Pen button. It stays highlighted while the pen is drawing.
struct PenToolButton: View {
    let run: DeskRun
    @ObservedObject private var pen = PenTool.shared

    var body: some View {
        Button { run("set_pen_tool", ["active": !pen.active]) } label: {
            Label("Pen", systemImage: "pencil.tip").padding(.horizontal, 9).frame(height: 28)
                .background(pen.active ? Desk.accent.opacity(0.25) : .clear, in: Capsule())
        }
        .accessibilityLabel(pen.active ? "Stop drawing with the pen" : "Draw a shape with the pen")
        .accessibilityIdentifier("editor-pen-tool")
    }
}
