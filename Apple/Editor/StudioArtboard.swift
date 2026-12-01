import SwiftUI
#if os(macOS)
import AppKit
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
    @State private var moving: GroupDrag?
    @State private var resizing: ResizeDrag?
    @ObservedObject private var canvas = EditorCanvasOptions.shared
    @Environment(\.linkedTextSource) private var textSource

    private struct GroupDrag {
        let members: Set<String>
        let dx: Double
        let dy: Double
        let guides: [CanvasGuide]
    }

    private struct ResizeDrag {
        let id: String
        let preview: SlideObject
        let guides: [CanvasGuide]
    }

    var body: some View {
        GeometryReader { viewport in
            let margin: CGFloat = viewport.size.width > 520 ? 32 : 16
            let width = max(1, min(viewport.size.width - margin * 2, (viewport.size.height - 36) * 16 / 9))
            let stage = CGSize(width: width, height: width * 9 / 16)
            ZStack {
                Color.clear
                ZStack {
                    SlideCanvas(slide: slide, media: media, backgroundOnly: true, showTransparency: !slide.hasAssignedMedia)
                        .onTapGesture { selection = nil }
                    if let color = slide.backgroundColor {
                        Color(slideHex: color).opacity(slide.backgroundOpacity ?? 1).allowsHitTesting(false)
                    }
                    if canvas.showsGrid { EditorCanvasGrid(stage: stage, gridSize: canvas.gridSize) }
                    if animationPreview != nil {
                        SlideCanvas(slide: slide, media: media, animate: true, hideBackdrop: true)
                            .id(animationPreview).allowsHitTesting(false)
                    } else {
                        ForEach(slide.objects.filter { $0.hidden != true }.sorted { $0.z < $1.z }) { object in
                            let selectedGroup = slide.objects.first { $0.id == selection }?.groupID
                            let selected = selection == object.id || (selectedGroup != nil && selectedGroup == object.groupID)
                            let movingObject = moving?.members.contains(object.id) == true
                            EditableSlideObject(object: object, preview: resizing?.id == object.id ? resizing?.preview : nil,
                                                slideID: slide.id, stage: stage, selected: selected,
                                                dx: movingObject ? moving?.dx ?? 0 : 0, dy: movingObject ? moving?.dy ?? 0 : 0,
                                                select: { selection = object.id }, inspect: edit,
                                                drag: { delta, completed in drag(object, by: delta, stage: stage, completed: completed) },
                                                cancelMove: { moving = nil },
                                                resize: { handle, delta, completed in resize(object, handle, by: delta, stage: stage, completed: completed) },
                                                cancelResize: { resizing = nil })
                        }
                    }
                    EditorCanvasGuides(guides: moving?.guides ?? resizing?.guides ?? [], stage: stage)
                }
                .frame(width: stage.width, height: stage.height)
                .coordinateSpace(name: "editable-slide")
                .clipped()
                .overlay { Rectangle().strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
            }
        }
        .onChange(of: slide.id) { moving = nil; resizing = nil }
    }

    private func drag(_ object: SlideObject, by delta: CGSize, stage: CGSize, completed: Bool) {
        let keys = CanvasDragKeys.current
        let dx = delta.width / stage.width, dy = delta.height / stage.height
        if completed {
            moving = nil
            var args = target.merging(["object_id": object.id, "dx": dx, "dy": dy]) { _, new in new }
            if keys.shift { args["constrain_axis"] = true }
            if keys.free { args["snap"] = false }
            run("drag_editor_object", args)
        } else {
            guard let members = try? slide.movableIndices([object.id], includeGroups: target["slide_id"] != nil) else {
                moving = nil
                return
            }
            let landing = canvas.placement(in: slide, object: object, members: members, dx: dx, dy: dy,
                                           snapping: !keys.free, constrainAxis: keys.shift, source: textSource)
            moving = GroupDrag(members: Set(members.map { slide.objects[$0].id }), dx: landing.dx, dy: landing.dy, guides: landing.guides)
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
            let result = canvas.resized(object, in: slide, change, snapping: !keys.free, source: textSource)
            resizing = ResizeDrag(id: object.id, preview: result.object, guides: result.guides)
        }
    }
}

/// Keys held during a canvas drag on Mac. Command places an object freely, Shift keeps a straight line or the proportions,
/// and Option resizes from the center. Each has a matching option in the drag and resize commands.
private struct CanvasDragKeys {
    var free = false
    var shift = false
    var option = false

    static var current: CanvasDragKeys {
        #if os(macOS)
        let flags = NSEvent.modifierFlags
        return CanvasDragKeys(free: flags.contains(.command), shift: flags.contains(.shift), option: flags.contains(.option))
        #else
        return CanvasDragKeys()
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
    let dx: Double
    let dy: Double
    let select: () -> Void
    let inspect: () -> Void
    let drag: (CGSize, Bool) -> Void
    let cancelMove: () -> Void
    let resize: (CanvasHandle, CGSize, Bool) -> Void
    let cancelResize: () -> Void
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
                if selected {
                    Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5).allowsHitTesting(false)
                }
            }
            .onTapGesture(count: 2) { select(); inspect() }
            .onTapGesture { select() }
            // A locked object can be selected and formatted but stays where it is.
            .gesture(moveGesture, including: object.isLocked ? .subviews : .all)
            .overlay {
                if selected && !object.isLocked {
                    GeometryReader { box in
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
            .rotationEffect(.degrees(object.angle ?? 0))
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
        if #available(macOS 15.0, *) {
            content.pointerStyle(.frameResize(position: position))
        } else {
            content
        }
        #else
        content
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
