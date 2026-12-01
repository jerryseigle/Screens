import SwiftUI

struct StudioArtboard: View {
    let slide: StudioSlide
    let media: MediaAsset?
    @Binding var selection: String?
    let animationPreview: UUID?
    let edit: () -> Void
    let update: (String, JSONRecord) -> Void
    let move: (String, Double, Double) -> Void
    @State private var moving: GroupDrag?
    @ObservedObject private var canvas = EditorCanvasOptions.shared

    private struct GroupDrag {
        let primary: String
        let members: Set<String>
        let dx: Double
        let dy: Double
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
                            EditableSlideObject(object: object, stage: stage, selected: selected,
                                                dx: movingObject ? moving?.dx ?? 0 : 0, dy: movingObject ? moving?.dy ?? 0 : 0,
                                                select: { selection = object.id }, inspect: edit,
                                                commit: { fields in update(object.id, fields) },
                                                drag: { delta, completed in
                                                    let dx = delta.width / stage.width, dy = delta.height / stage.height
                                                    if completed {
                                                        moving = nil
                                                        move(object.id, dx, dy)
                                                    } else {
                                                        let members = (try? slide.indicesForSelection([object.id], includeGroups: true)) ?? []
                                                        let shift = canvas.dragShift(in: slide, object: object, members: members, dx: dx, dy: dy)
                                                        moving = GroupDrag(primary: object.id, members: Set(members.map { slide.objects[$0].id }), dx: shift.x, dy: shift.y)
                                                    }
                                                }, cancelMove: { moving = nil })
                        }
                    }
                }
                .frame(width: stage.width, height: stage.height)
                .overlay { guides(stage: stage) }
                .coordinateSpace(name: "editable-slide")
                .clipped()
                .overlay { Rectangle().strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
            }
        }
        .onChange(of: slide.id) { moving = nil }

    }

    /// Lines across the middle of the canvas while a dragged object's center crosses it.
    @ViewBuilder private func guides(stage: CGSize) -> some View {
        if canvas.showsGuides, let moving, let object = slide.objects.first(where: { $0.id == moving.primary }) {
            let x = object.x + moving.dx, y = object.y + moving.dy
            ZStack {
                if abs(x - 0.5) < 0.003 { Rectangle().fill(Desk.live).frame(width: 1).frame(maxHeight: .infinity) }
                if abs(y - 0.5) < 0.003 { Rectangle().fill(Desk.live).frame(height: 1).frame(maxWidth: .infinity) }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct EditableSlideObject: View {
    let object: SlideObject
    let stage: CGSize
    let selected: Bool
    let dx: Double
    let dy: Double
    let select: () -> Void
    let inspect: () -> Void
    let commit: (JSONRecord) -> Void
    let drag: (CGSize, Bool) -> Void
    let cancelMove: () -> Void
    @GestureState private var dragging = false
    @GestureState private var resize = CGSize.zero

    var body: some View {
        let preview = resized(by: resize)
        SlideObjectArtwork(object: preview, size: stage)
            .opacity(object.opacity ?? 1)
            .frame(minHeight: object.elementKind == .text ? 10 : 0)
            .contentShape(Rectangle())
            .overlay {
                if selected {
                    Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5)
                        .overlay(alignment: .topLeading) { handle(size: 8).offset(x: -4, y: -4) }
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture(count: 2) { select(); inspect() }
            .onTapGesture { select() }
            // A locked object can be selected and formatted but stays where it is.
            .gesture(moveGesture, including: object.isLocked ? .subviews : .all)
            .overlay(alignment: .topTrailing) {
                if selected && object.isLocked {
                    Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .padding(4).background(Desk.accent, in: Circle()).offset(x: 9, y: -9)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if selected && !object.isLocked {
                    handle(size: 9).frame(width: 23, height: 23)
                        .contentShape(Rectangle()).highPriorityGesture(resizeGesture)
                        .offset(x: 11, y: 11)
                        .accessibilityHidden(true)
                }
            }
            .rotationEffect(.degrees(object.angle ?? 0))
            .position(x: (object.x + dx) * stage.width, y: (object.y + dy) * stage.height)
            .onChange(of: dragging) { if !dragging { cancelMove() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Canvas object, " + (object.text.isEmpty ? object.elementKind.rawValue : object.text))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { select(); inspect() }
    }

    private func handle(size: CGFloat) -> some View {
        Circle().fill(.white).overlay { Circle().strokeBorder(Desk.accent, lineWidth: 1.5) }
            .frame(width: size, height: size).shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5)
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
    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("editable-slide"))
            .updating($resize) { value, resize, _ in resize = value.translation }
            .onEnded { value in
                let next = resized(by: value.translation)
                var fields: JSONRecord = ["width": next.boxWidth]
                if let height = next.height { fields["height"] = height }
                commit(fields)
            }
    }
    private func resized(by delta: CGSize) -> SlideObject {
        guard delta != .zero else { return object }
        let angle = -(object.angle ?? 0) * .pi / 180
        let dx = delta.width * cos(angle) - delta.height * sin(angle)
        let dy = delta.width * sin(angle) + delta.height * cos(angle)
        var next = object
        next.width = min(2, max(0.01, object.boxWidth + 2 * dx / stage.width))
        if object.styling.flag("keep_proportions"), object.elementKind != .text || object.height != nil {
            next.height = min(2, max(0.01, object.boxHeight * next.boxWidth / object.boxWidth))
        } else if object.elementKind != .text || object.height != nil {
            next.height = min(2, max(0.01, object.boxHeight + 2 * dy / stage.height))
        }
        return next
    }
}
