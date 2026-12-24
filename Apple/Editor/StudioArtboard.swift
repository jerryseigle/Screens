import SwiftUI
#if os(macOS)
import AppKit
#else
import GameController
#endif

/// The editable canvas shared by the slide editor and the theme editor. Moving and resizing preview here
/// and finish through drag_editor_object and resize_editor_object, so the pointer and a chatbot land in the same place.
struct StudioArtboard: View {
    let slide: StudioSlide
    let media: MediaAsset?
    /// `["slide_id": …]` or `["theme_id": …]`: what the drag and resize commands change.
    let target: JSONRecord
    @Binding var selection: String?
    let animationPreview: UUID?
    let edit: () -> Void
    let run: (String, JSONRecord) -> Void
    /// Objects selected together with Shift-click or a drag across the canvas. The slide editor keeps them for arranging.
    var multiSelection: Binding<Set<String>>? = nil
    @State private var moving: GroupDrag?
    /// The selection rectangle being dragged across empty canvas, in stage points.
    @State private var marquee: CGRect?
    @State private var resizing: ResizeDrag?
    /// Where the stage sits in the scrolling viewport, so the rulers line up with it.
    @State private var stageFrame = CGRect.zero
    /// A guide being dragged out of a ruler or along the canvas, in canvas pixels.
    @State private var guideDrag: PlacedGuide?
    @GestureState private var pinch: CGFloat = 1
    @ObservedObject private var canvas = EditorCanvasOptions.shared
    @ObservedObject private var pen = PenTool.shared
    @ObservedObject private var typing = CanvasTyping.shared
    @ObservedObject private var mediaDrop = CanvasMediaDrop.shared
    @State private var dropTargeted = false
    @Environment(\.linkedTextSource) private var textSource

    private struct GroupDrag {
        let members: Set<String>
        let dx: Double
        let dy: Double
        let guides: [CanvasGuide]
        /// Option is held, so the objects stay and copies move.
        var copying = false
    }

    private struct ResizeDrag {
        let id: String
        let preview: SlideObject
        let guides: [CanvasGuide]
    }

    var body: some View {
        GeometryReader { viewport in
            let ruler: CGFloat = canvas.showsRulers ? 18 : 0
            let area = CGSize(width: max(1, viewport.size.width - ruler), height: max(1, viewport.size.height - ruler))
            let margin: CGFloat = area.width > 520 ? 32 : 16
            // A stage layout can be another shape than 16:9, so the artboard fits the drawing's own size.
            let fitted = max(1, min(area.width - margin * 2, (area.height - 36) * CanvasAlignment.canvas.aspect))
            // Points per canvas pixel. A pinch in progress scales whatever zoom is set.
            let baseScale = canvas.zoom.map { $0 / 100 } ?? (fitted / CanvasAlignment.width)
            let scale = baseScale * pinch
            let stage = CGSize(width: CanvasAlignment.width * scale, height: CanvasAlignment.height * scale)
            VStack(spacing: 0) {
                if ruler > 0 {
                    HStack(spacing: 0) {
                        Rectangle().fill(Desk.inset).frame(width: ruler, height: ruler)
                        CanvasRuler(vertical: false, origin: stageFrame.minX, scale: scale, marked: markedSpan(vertical: false))
                            .gesture(rulerDrag(.horizontal, ruler: ruler, scale: scale))
                            .help("Drag down onto the slide to place a guide")
                    }
                    .frame(height: ruler)
                }
                HStack(spacing: 0) {
                    if ruler > 0 {
                        CanvasRuler(vertical: true, origin: stageFrame.minY, scale: scale, marked: markedSpan(vertical: true)).frame(width: ruler)
                            .gesture(rulerDrag(.vertical, ruler: ruler, scale: scale))
                            .help("Drag right onto the slide to place a guide")
                    }
                    ScrollView([.horizontal, .vertical]) {
                        stageView(stage)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("artboard-viewport")) } action: { stageFrame = $0 }
                            .padding(.horizontal, margin).padding(.vertical, 18)
                            .frame(minWidth: area.width, minHeight: area.height)
                    }
                    .accessibilityIdentifier("editor-canvas-scroll")
                    .scrollIndicators(canvas.zoom == nil ? .hidden : .automatic)
                    .coordinateSpace(name: "artboard-viewport")
                    .simultaneousGesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in
                            let percent = min(400, max(10, baseScale * 100 * value.magnification))
                            run("set_editor_canvas", ["zoom": (percent * 10).rounded() / 10])
                        })
                    .overlay(alignment: .bottomTrailing) { CanvasZoomControl(run: run).padding(10) }
                }
            }
            .coordinateSpace(name: "artboard")
            .onChange(of: fitted, initial: true) { canvas.recordFittedZoom(fitted / CanvasAlignment.width * 100) }
        }
        .onChange(of: slide.id) {
            moving = nil; resizing = nil
            if pen.active { pen.cancel() }
            typing.stop()
            mediaDrop.leave()
        }
        .onChange(of: selection) {
            if let id = typing.objectID, selection != id { typing.stop() }
            if let editing = pen.editingPathID, selection != editing { pen.editPoints(of: nil) }
        }
        .onDisappear {
            if pen.active { pen.cancel() }
            pen.editPoints(of: nil)
            typing.stop()
            mediaDrop.leave()
        }
    }

    private func stageView(_ stage: CGSize) -> some View {
        ZStack {
            SlideCanvas(slide: slide, canvas: CanvasAlignment.canvas, media: media, backgroundOnly: true, showTransparency: !slide.hasAssignedMedia)
                .onTapGesture { CanvasTyping.releaseKeyboard(); typing.stop(); mediaDrop.leave(); selection = nil; multiSelection?.wrappedValue = [] }
                // Double-clicking an empty place adds a text box there, ready to type.
                .simultaneousGesture(SpatialTapGesture(count: 2, coordinateSpace: .named("editable-slide")).onEnded { tap in
                    guard animationPreview == nil else { return }
                    let place: JSONRecord = ["x": min(1, max(0, tap.location.x / stage.width)), "y": min(1, max(0, tap.location.y / stage.height))]
                    // After the second click has also been handled as a click on nothing, which ends typing.
                    Task { run("add_canvas_text", place) }
                })
                .contextMenu {
                    Button { run("paste_objects", [:]) } label: { MenuPictureLabel("Paste", systemImage: "doc.on.clipboard") }.disabled(!EditorObjects.clipboardHasObjects)
                    Button { run("select_all_objects", [:]) } label: { MenuPictureLabel("Select all", systemImage: "checkmark.rectangle.stack") }.disabled(slide.objects.isEmpty)
                }
                .gesture(marqueeGesture(stage), including: multiSelection == nil ? .subviews : .all)
            if let color = slide.backgroundColor {
                Color(slideHex: color).opacity(slide.backgroundOpacity ?? 1).allowsHitTesting(false)
            }
            if canvas.showsGrid { EditorCanvasGrid(stage: stage, gridSize: canvas.gridSize) }
            if animationPreview != nil {
                SlideCanvas(slide: slide, canvas: CanvasAlignment.canvas, media: media, animate: true, hideBackdrop: true)
                    .id(animationPreview).allowsHitTesting(false)
            } else {
                if let moving, moving.copying {
                    ForEach(slide.objects.filter { moving.members.contains($0.id) && $0.hidden != true }.sorted { $0.z < $1.z }) { original($0, stage: stage) }
                }
                ForEach(slide.objects.filter { $0.hidden != true }.sorted { $0.z < $1.z }) { object in
                    if typing.objectID == object.id, CanvasTyping.canType(in: object) {
                        typingBox(object, stage: stage)
                    } else {
                        editable(object, stage: stage)
                    }
                }
            }
            PlacedGuidesLayer(guides: placedGuides, dragging: guideDrag, stage: stage, color: target["theme_id"] != nil ? Desk.themeGuide : Desk.slideGuide,
                              move: movePlacedGuide, remove: { removePlacedGuide($0) })
            EditorCanvasGuides(guides: moving?.guides ?? resizing?.guides ?? [], stage: stage)
            if let marquee {
                Rectangle().fill(Desk.accent.opacity(0.12)).overlay { Rectangle().strokeBorder(Desk.accent, lineWidth: 1) }
                    .frame(width: marquee.width, height: marquee.height)
                    .position(x: marquee.midX, y: marquee.midY)
                    .allowsHitTesting(false)
            }
            if pen.active { PenCanvasLayer(stage: stage) }
            if dropTargeted { Rectangle().strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 3])).allowsHitTesting(false).accessibilityHidden(true) }
            if let drop = mediaDrop.pending, drop.target["slide_id"] as? String == slide.id {
                CanvasDropQuestion(count: drop.assets.count, run: run)
                    .position(x: min(max(130, drop.x * stage.width), max(130, stage.width - 130)), y: min(max(30, drop.y * stage.height), max(30, stage.height - 30)))
            }
        }
        .frame(width: stage.width, height: stage.height)
        .environment(\.canvasDesignSize, CanvasAlignment.canvas)
        .coordinateSpace(name: "editable-slide")
        .clipped()
        .onDrop(of: DeskDrag.accepted.map(\.identifier), isTargeted: $dropTargeted) { providers, place in
            mediaDrop.receive(providers, x: place.x / stage.width, y: place.y / stage.height, on: target, in: ScreensSession.store)
        }
        .overlay { Rectangle().strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
    }

    // MARK: Placed guides

    private var placedGuides: [PlacedGuide] {
        canvas.placedGuides(slideID: target["slide_id"] as? String, themeID: target["theme_id"] as? String, in: ScreensSession.store)
    }

    /// The presentation or theme layout the placed guides belong to, as the guide commands name it.
    private var guideTarget: JSONRecord {
        if let theme = target["theme_id"] { return ["theme_id": theme] }
        let item = ScreensSession.store.service.items.first { $0.slides.contains { $0.id == slide.id } }
        return ["item_id": item?.id ?? ""]
    }

    /// Dragging out of a ruler previews a new guide and places it where it is released on the slide.
    private func rulerDrag(_ orientation: CanvasGuide.Orientation, ruler: CGFloat, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("artboard"))
            .onChanged { value in
                let position = orientation == .horizontal
                    ? (value.location.y - ruler - stageFrame.minY) / scale
                    : (value.location.x - ruler - stageFrame.minX) / scale
                guideDrag = PlacedGuide(id: "new", orientation: orientation, position: Double(position))
            }
            .onEnded { _ in
                defer { guideDrag = nil }
                guard let guide = guideDrag, guide.id == "new" else { return }
                let length = orientation == .vertical ? CanvasAlignment.width : CanvasAlignment.height
                guard (0...length).contains(guide.position) else { return }
                run("add_canvas_guide", guideTarget.merging(["orientation": orientation.rawValue, "position": (guide.position * 10).rounded() / 10]) { _, new in new })
            }
    }

    private func movePlacedGuide(_ guide: PlacedGuide, to position: Double, completed: Bool) {
        guard completed else {
            guideDrag = PlacedGuide(id: guide.id, orientation: guide.orientation, position: position)
            return
        }
        guideDrag = nil
        let length = guide.orientation == .vertical ? CanvasAlignment.width : CanvasAlignment.height
        // Dragging a guide off the slide removes it, like dragging it back into the ruler.
        if (0...length).contains(position) {
            run("move_canvas_guide", guideTarget.merging(["guide_id": guide.id, "position": (position * 10).rounded() / 10]) { _, new in new })
        } else {
            removePlacedGuide(guide.id)
        }
    }

    private func removePlacedGuide(_ id: String) {
        run("remove_canvas_guide", guideTarget.merging(["guide_id": id]) { _, new in new })
    }

    /// The selected object's extent in canvas pixels, which the rulers highlight as ProPresenter's do.
    private func markedSpan(vertical: Bool) -> ClosedRange<Double>? {
        guard let id = selection, let object = slide.objects.first(where: { $0.id == id }) else { return nil }
        let shown = resizing?.id == id ? resizing?.preview ?? object : object
        var box = shown.canvasBounds(drawnHeight: canvas.naturalHeight(of: shown, in: slide.id, source: textSource))
        if moving?.members.contains(id) == true {
            box = box.offset((moving?.dx ?? 0) * CanvasAlignment.width, (moving?.dy ?? 0) * CanvasAlignment.height)
        }
        return vertical ? box.minY...box.maxY : box.minX...box.maxX
    }

    /// The box being typed in stands upright and without handles until typing is finished.
    private func typingBox(_ object: SlideObject, stage: CGSize) -> some View {
        let natural = canvas.naturalHeight(of: object, in: slide.id, source: textSource).map { $0 * stage.height / CanvasAlignment.height }
        let onSlide = target["slide_id"] != nil
        return CanvasTypingBox(store: ScreensSession.store, object: object, stage: stage, height: natural ?? object.boxHeight * stage.height, run: run, commit: { words in
            if onSlide { run("edit_slide_object", ["object_id": object.id, "text": words]) }
            else { run("edit_theme_element", target.merging(["element_id": object.id, "text": words]) { _, new in new }) }
        }, onSlide: onSlide)
        .position(x: object.x * stage.width, y: object.y * stage.height)
        .id(object.id + "-typing")
    }

    /// An object as it stays while Option-dragging pulls a copy off it.
    private func original(_ object: SlideObject, stage: CGSize) -> some View {
        SlideObjectArtwork(object: object, size: stage)
            .opacity(object.opacity ?? 1)
            .frame(height: canvas.naturalHeight(of: object, in: slide.id, source: textSource).map { $0 * stage.height / CanvasAlignment.height })
            .rotationEffect(.degrees(object.angle ?? 0))
            .position(x: object.x * stage.width, y: object.y * stage.height)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func editable(_ object: SlideObject, stage: CGSize) -> some View {
        let selectedGroup = slide.objects.first { $0.id == selection }?.groupID
        let selected = selection == object.id || (selectedGroup != nil && selectedGroup == object.groupID)
        let movingObject = moving?.members.contains(object.id) == true
        let together = multiSelection?.wrappedValue.contains(object.id) == true
        let preview: SlideObject? = resizing?.id == object.id ? resizing?.preview : nil
        let editingPoints = pen.editingPathID == object.id && object.elementKind == .path && !object.isLocked
        let inspect: () -> Void = {
            if object.elementKind == .path && !object.isLocked { run("set_path_point_editing", ["object_id": object.id]) }
            else { edit() }
            if CanvasTyping.canType(in: object) { run("start_canvas_typing", ["object_id": object.id]) }
        }
        return EditableSlideObject(object: object, preview: preview, slideID: slide.id, stage: stage, selected: selected,
                                   turns: selection == object.id,
                                   highlighted: together && !selected,
                                   editingPoints: editingPoints,
                                   dx: movingObject ? moving?.dx ?? 0 : 0, dy: movingObject ? moving?.dy ?? 0 : 0,
                                   select: { choose(object) }, inspect: inspect,
                                   drag: { delta, completed in drag(object, by: delta, stage: stage, completed: completed) },
                                   cancelMove: { moving = nil },
                                   resize: { handle, delta, completed in resize(object, handle, by: delta, stage: stage, completed: completed) },
                                   cancelResize: { resizing = nil },
                                   turn: { angle, completed in turn(object, to: angle, completed: completed) },
                                   movePoints: { change, completed in movePoints(object, change, completed: completed) })
            .contextMenu { EditorObjectMenu(store: ScreensSession.store, object: object, target: target) }
    }

    /// Turning previews like a resize and finishes with the edit command. Shift turns in steps of 15°, and upright pulls
    /// a little unless Command is held.
    private func turn(_ object: SlideObject, to angle: Double, completed: Bool) {
        let keys = CanvasDragKeys.current
        let angle = CanvasTurn.settled(angle, steps: keys.shift, free: keys.free)
        if completed {
            resizing = nil
            if target["theme_id"] != nil { run("edit_theme_element", target.merging(["element_id": object.id, "angle": angle]) { _, new in new }) }
            else { run("edit_slide_object", ["object_id": object.id, "angle": angle]) }
        } else {
            var preview = object
            preview.angle = angle
            resizing = ResizeDrag(id: object.id, preview: preview, guides: [])
        }
    }

    /// Shift-click adds an object to the selection or takes it out. A plain click on another object starts over.
    private func choose(_ object: SlideObject) {
        if typing.objectID != object.id { typing.stop() }
        guard let multi = multiSelection else { selection = object.id; return }
        if CanvasDragKeys.current.shift {
            var chosen = multi.wrappedValue
            if chosen.isEmpty, let current = selection { chosen.insert(current) }
            if chosen.contains(object.id) { chosen.remove(object.id) } else { chosen.insert(object.id) }
            multi.wrappedValue = chosen
        } else if !multi.wrappedValue.contains(object.id) {
            if !multi.wrappedValue.isEmpty { multi.wrappedValue = [] }
        }
        selection = object.id
    }

    /// Dragging across empty canvas selects every object the rectangle touches.
    private func marqueeGesture(_ stage: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("editable-slide"))
            .onChanged { value in
                marquee = CGRect(x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y),
                                 width: abs(value.location.x - value.startLocation.x), height: abs(value.location.y - value.startLocation.y))
            }
            .onEnded { _ in
                defer { marquee = nil }
                guard let marquee else { return }
                let sx = stage.width / CanvasAlignment.width, sy = stage.height / CanvasAlignment.height
                let rectangle: JSONRecord = ["x": marquee.minX / sx, "y": marquee.minY / sy,
                                             "width": marquee.width / sx, "height": marquee.height / sy]
                run("select_editor_region", target.merging(rectangle) { _, new in new })
            }
    }

    /// The objects a drag moves: the whole multiple selection when the dragged object is part of it.
    private func dragged(_ object: SlideObject) -> [String] {
        guard let chosen = multiSelection?.wrappedValue, chosen.count > 1, chosen.contains(object.id) else { return [object.id] }
        return [object.id] + chosen.filter { $0 != object.id }.sorted()
    }

    private func drag(_ object: SlideObject, by delta: CGSize, stage: CGSize, completed: Bool) {
        let keys = CanvasDragKeys.current
        let dx = delta.width / stage.width, dy = delta.height / stage.height
        let ids = dragged(object)
        if completed {
            moving = nil
            var args = target.merging(["object_id": object.id, "dx": dx, "dy": dy]) { _, new in new }
            if ids.count > 1 { args["object_ids"] = Array(ids.dropFirst()) }
            if keys.shift { args["constrain_axis"] = true }
            if keys.free { args["snap"] = false }
            if keys.option { args["copy"] = true }
            run("drag_editor_object", args)
        } else {
            guard let members = try? slide.movableIndices(ids, includeGroups: true) else {
                moving = nil
                return
            }
            let landing = canvas.placement(in: slide, object: object, members: members, dx: dx, dy: dy,
                                           snapping: !keys.free, constrainAxis: keys.shift, source: textSource, placed: placedGuides)
            moving = GroupDrag(members: Set(members.map { slide.objects[$0].id }), dx: landing.dx, dy: landing.dy, guides: landing.guides, copying: keys.option)
        }
    }

    /// Point edits preview like a resize and finish with the edit command, which fits the box around the points.
    private func movePoints(_ object: SlideObject, _ change: PathPointEdit.Change, completed: Bool) {
        if completed {
            resizing = nil
            var args = target.merging(change.arguments) { _, new in new }
            args["object_id"] = object.id
            run("edit_path_point", args)
        } else if let points = try? change.points(for: object) {
            var preview = object
            preview.pathPoints = points
            resizing = ResizeDrag(id: object.id, preview: preview, guides: [])
        }
    }

    private func resize(_ object: SlideObject, _ handle: CanvasHandle, by delta: CGSize, stage: CGSize, completed: Bool) {
        let keys = CanvasDragKeys.current
        let dx = delta.width / stage.width, dy = delta.height / stage.height
        if completed {
            resizing = nil
            var args = target.merging(["object_id": object.id, "handle": handle.rawValue, "dx": dx, "dy": dy]) { _, new in new }
            if keys.shift { args["keep_proportions"] = true }
            if keys.option { args["from_center"] = true }
            if keys.free { args["snap"] = false }
            run("resize_editor_object", args)
        } else {
            let change = CanvasResize(handle: handle, dx: dx * CanvasAlignment.width, dy: dy * CanvasAlignment.height,
                                      proportional: keys.shift || object.styling.flag("keep_proportions"), fromCenter: keys.option)
            let result = canvas.resized(object, in: slide, change, snapping: !keys.free, source: textSource, placed: placedGuides)
            resizing = ResizeDrag(id: object.id, preview: result.object, guides: result.guides)
        }
    }
}

/// Keys held during a canvas drag on Mac. Command places an object freely, Shift keeps a straight line or the proportions,
/// and Option resizes from the center or, when moving, leaves the original and moves a copy. Each has a matching option in the drag and resize commands.
private struct CanvasDragKeys {
    var free = false
    var shift = false
    var option = false

    static var current: CanvasDragKeys {
        #if os(macOS)
        let flags = NSEvent.modifierFlags
        return CanvasDragKeys(free: flags.contains(.command), shift: flags.contains(.shift), option: flags.contains(.option))
        #else
        // The keys held on an iPad's keyboard, read as the Mac reads its own.
        guard let keys = GCKeyboard.coalesced?.keyboardInput else { return CanvasDragKeys() }
        func held(_ codes: GCKeyCode...) -> Bool { codes.contains { keys.button(forKeyCode: $0)?.isPressed == true } }
        return CanvasDragKeys(free: held(.leftGUI, .rightGUI), shift: held(.leftShift, .rightShift), option: held(.leftAlt, .rightAlt))
        #endif
    }
}

private struct EditableSlideObject: View {
    let object: SlideObject
    /// The object as it would be after the resize in progress.
    let preview: SlideObject?
    let slideID: String
    let stage: CGSize
    let selected: Bool
    /// The one object the turn handle is for, when a whole group is selected.
    let turns: Bool
    /// Part of a multiple selection: outlined, without handles.
    let highlighted: Bool
    /// A path showing its points for editing instead of its resize handles.
    let editingPoints: Bool
    let dx: Double
    let dy: Double
    let select: () -> Void
    let inspect: () -> Void
    let drag: (CGSize, Bool) -> Void
    let cancelMove: () -> Void
    let resize: (CanvasHandle, CGSize, Bool) -> Void
    let cancelResize: () -> Void
    let turn: (Double, Bool) -> Void
    let movePoints: (PathPointEdit.Change, Bool) -> Void
    @GestureState private var dragging = false
    @GestureState private var resizingActive = false
    @Environment(\.linkedTextSource) private var textSource

    var body: some View {
        let shown = preview ?? object
        let naturalHeight = EditorCanvasOptions.shared.naturalHeight(of: shown, in: slideID, source: textSource)
        SlideObjectArtwork(object: shown, size: stage)
            .opacity(object.opacity ?? 1)
            .frame(height: naturalHeight.map { $0 * stage.height / CanvasAlignment.height })
            .contentShape(Rectangle())
            .overlay {
                if selected || highlighted {
                    Rectangle().strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 1.5, dash: highlighted ? [4, 3] : [])).allowsHitTesting(false)
                }
            }
            .onTapGesture(count: 2) { select(); inspect() }
            .onTapGesture { select() }
            // A locked object can be selected and formatted but stays where it is.
            .gesture(moveGesture, including: object.isLocked || editingPoints ? .subviews : .all)
            .overlay {
                if editingPoints && !object.isLocked {
                    PathPointHandles(points: object.pathPoints ?? [], shown: shown.pathPoints ?? [], edit: movePoints)
                } else if selected && !object.isLocked {
                    GeometryReader { box in
                        if turns {
                            TurnHandle(object: object, angle: shown.angle ?? 0, box: box.size, stage: stage, turning: $resizingActive, turn: turn)
                        }
                        ForEach(CanvasHandle.handles(for: object.elementKind, width: box.size.width, height: box.size.height), id: \.self) { handle in
                            knob
                                .frame(width: 22, height: 22).contentShape(Rectangle())
                                .modifier(ResizePointer(handle: handle))
                                .highPriorityGesture(resizeGesture(handle))
                                .position(x: box.size.width * (handle.x + 1) / 2, y: box.size.height * (handle.y + 1) / 2)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selected && object.isLocked {
                    Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .padding(4).background(Desk.accent, in: Circle()).offset(x: 9, y: -9)
                        .accessibilityHidden(true)
                }
            }
            .rotationEffect(.degrees(shown.angle ?? 0))
            .position(x: (shown.x + dx) * stage.width, y: (shown.y + dy) * stage.height)
            .onChange(of: dragging) { if !dragging { cancelMove() } }
            .onChange(of: resizingActive) { if !resizingActive { cancelResize() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Canvas object, " + (object.text.isEmpty ? object.elementKind.rawValue : object.text))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { select(); inspect() }
    }

    private var knob: some View {
        Circle().fill(.white).overlay { Circle().strokeBorder(Desk.accent, lineWidth: 1.5) }
            .frame(width: 9, height: 9).shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5)
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("editable-slide"))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                if !selected { select() }
                drag(value.translation, false)
            }
            .onEnded { value in
                select()
                drag(value.translation, true)
            }
    }

    private func resizeGesture(_ handle: CanvasHandle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("editable-slide"))
            .updating($resizingActive) { _, active, _ in active = true }
            .onChanged { value in resize(handle, value.translation, false) }
            .onEnded { value in resize(handle, value.translation, true) }
    }
}

/// The Mac's resize pointer over each handle.
private struct ResizePointer: ViewModifier {
    let handle: CanvasHandle

    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 15.0, iOS 18.0, *) {
            content.pointerStyle(.frameResize(position: position))
        } else {
            content
        }
        #else
        // iPadOS's pointer highlights what it is over; it has no resize arrows.
        content.hoverEffect(.highlight)
        #endif
    }

    #if os(macOS)
    @available(macOS 15.0, *)
    private var position: FrameResizePosition {
        switch handle {
        case .topLeft: .topLeading
        case .top: .top
        case .topRight: .topTrailing
        case .right: .trailing
        case .bottomRight: .bottomTrailing
        case .bottom: .bottom
        case .bottomLeft: .bottomLeading
        case .left: .leading
        }
    }
    #endif
}

/// A pixel ruler along the top or left of the canvas. It follows the stage as it scrolls and zooms,
/// labels canvas pixels, and highlights the selected object's extent.
struct CanvasRuler: View {
    let vertical: Bool
    /// Where canvas pixel 0 falls along the ruler, in points.
    let origin: CGFloat
    /// Points per canvas pixel.
    let scale: CGFloat
    let marked: ClosedRange<Double>?

    var body: some View {
        Canvas { context, size in
            let length = vertical ? size.height : size.width
            let thickness = vertical ? size.width : size.height
            func line(_ at: CGFloat, _ depth: CGFloat) -> Path {
                var path = Path()
                if vertical { path.move(to: CGPoint(x: thickness - depth, y: at)); path.addLine(to: CGPoint(x: thickness, y: at)) }
                else { path.move(to: CGPoint(x: at, y: thickness - depth)); path.addLine(to: CGPoint(x: at, y: thickness)) }
                return path
            }
            if let marked {
                let start = origin + CGFloat(marked.lowerBound) * scale, end = origin + CGFloat(marked.upperBound) * scale
                let band = vertical ? CGRect(x: 0, y: start, width: thickness, height: end - start) : CGRect(x: start, y: 0, width: end - start, height: thickness)
                context.fill(Path(band), with: .color(Desk.accent.opacity(0.3)))
            }
            // Labeled steps at least 50 points apart, with minor ticks between them.
            let major = [10.0, 20, 50, 100, 200, 500, 1000, 2000].first { $0 * scale >= 50 } ?? 2000
            let minor = major / 5
            let first = floor(Double(-origin / scale) / minor) * minor
            let last = Double((length - origin) / scale)
            var value = first
            while value <= last {
                let at = origin + CGFloat(value) * scale
                let labeled = value.truncatingRemainder(dividingBy: major) == 0
                context.stroke(line(at, labeled ? thickness * 0.6 : thickness * 0.25), with: .color(Desk.secondary.opacity(labeled ? 0.9 : 0.5)), lineWidth: 1)
                if labeled {
                    let text = Text(Int(value).formatted()).font(.system(size: 8.5, weight: .medium).monospacedDigit()).foregroundStyle(Desk.secondary)
                    if vertical {
                        var turned = context
                        turned.translateBy(x: 3, y: at + 2)
                        turned.rotate(by: .degrees(90))
                        turned.draw(text, at: .zero, anchor: .bottomLeading)
                    } else {
                        context.draw(text, at: CGPoint(x: at + 3, y: 1), anchor: .topLeading)
                    }
                }
                value += minor
            }
            var edge = Path()
            if vertical { edge.move(to: CGPoint(x: thickness - 0.5, y: 0)); edge.addLine(to: CGPoint(x: thickness - 0.5, y: length)) }
            else { edge.move(to: CGPoint(x: 0, y: thickness - 0.5)); edge.addLine(to: CGPoint(x: length, y: thickness - 0.5)) }
            context.stroke(edge, with: .color(Desk.secondary.opacity(0.3)), lineWidth: 1)
        }
        .background(Desk.inset)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Zoom out, the zoom menu and zoom in, with the ruler switch, floating in the canvas corner.
struct CanvasZoomControl: View {
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var canvas = EditorCanvasOptions.shared

    var body: some View {
        HStack(spacing: 2) {
            Button { run("set_editor_canvas", ["zoom_step": "out"]) } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(DeskIconButton(size: 24)).deskIcon("Zoom out")
            Menu {
                Button("Fit Slide") { run("set_editor_canvas", ["zoom_fit": true]) }
                Button("Actual Size") { run("set_editor_canvas", ["zoom": 100]) }
                Divider()
                ForEach([25.0, 50, 75, 100, 150, 200, 400], id: \.self) { percent in
                    Button(Int(percent).formatted() + "%") { run("set_editor_canvas", ["zoom": percent]) }
                }
            } label: {
                Text(canvas.zoom == nil ? "Fit" : Int((canvas.zoom ?? 100).rounded()).formatted() + "%")
                    .font(Desk.font(size: 11, weight: .semibold).monospacedDigit()).frame(minWidth: 36)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Zoom").accessibilityValue(canvas.zoom == nil ? "Fit slide" : "\(Int(canvas.zoom ?? 100)) percent")
            Button { run("set_editor_canvas", ["zoom_step": "in"]) } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(DeskIconButton(size: 24)).deskIcon("Zoom in")
            DeskRule(vertical: true).frame(height: 14).padding(.horizontal, 2)
            Button { run("set_editor_canvas", ["show_rulers": !canvas.showsRulers]) } label: { Image(systemName: "ruler") }
                .buttonStyle(DeskIconButton(size: 24, active: canvas.showsRulers)).deskIcon(canvas.showsRulers ? "Hide rulers" : "Show rulers")
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .deskGlass(in: Capsule())
    }
}

/// Guide lines placed from the rulers. Drag one to move it, off the slide to remove it, or right-click it.
struct PlacedGuidesLayer: View {
    let guides: [PlacedGuide]
    /// A guide being dragged, or a new one coming out of a ruler.
    let dragging: PlacedGuide?
    let stage: CGSize
    let color: Color
    let move: (PlacedGuide, Double, Bool) -> Void
    let remove: (String) -> Void

    var body: some View {
        let scale = stage.width / CanvasAlignment.width
        ZStack(alignment: .topLeading) {
            ForEach(guides) { guide in
                let shown = dragging?.id == guide.id ? dragging! : guide
                line(shown, scale: scale)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("editable-slide"))
                        .onChanged { move(guide, position($0.location, guide.orientation, scale), false) }
                        .onEnded { move(guide, position($0.location, guide.orientation, scale), true) })
                    .contextMenu {
                        Button(role: .destructive) { remove(guide.id) } label: { MenuPictureLabel("Remove Guide", systemImage: "trash") }
                        Button(role: .destructive) { remove("all") } label: { MenuPictureLabel("Remove All Guides", systemImage: "trash.slash") }
                    }
            }
            if let dragging, dragging.id == "new" { line(dragging, scale: scale).allowsHitTesting(false) }
        }
        .frame(width: stage.width, height: stage.height, alignment: .topLeading)
    }

    private func position(_ location: CGPoint, _ orientation: CanvasGuide.Orientation, _ scale: CGFloat) -> Double {
        Double((orientation == .vertical ? location.x : location.y) / scale)
    }

    /// A one-point line with a wider strip around it that takes the pointer.
    private func line(_ guide: PlacedGuide, scale: CGFloat) -> some View {
        let at = CGFloat(guide.position) * scale
        let vertical = guide.orientation == .vertical
        return ZStack {
            Color.clear.contentShape(Rectangle())
            Rectangle().fill(color).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
        }
        .frame(width: vertical ? 7 : stage.width, height: vertical ? stage.height : 7)
        .position(x: vertical ? at : stage.width / 2, y: vertical ? stage.height / 2 : at)
        .modifier(GuidePointer(vertical: vertical))
        .accessibilityHidden(true)
    }
}

/// The Mac's resize pointer over a placed guide.
private struct GuidePointer: ViewModifier {
    let vertical: Bool
    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 15.0, iOS 18.0, *) {
            content.pointerStyle(.frameResize(position: vertical ? .trailing : .bottom))
        } else {
            content
        }
        #else
        content.hoverEffect(.highlight)
        #endif
    }
}
