import SwiftUI

/// A service item's slide editor stays in the same workspace as its service list and outputs.
struct SlideEditorWorkspace: View {
    @ObservedObject var store: StudioStore
    let done: () -> Void
    @ObservedObject private var editor = EditorWorkspaceState.shared
    @State private var dropPreview = SlideDropPreview()

    var body: some View {
        Group {
            if let item = store.selectedItem {
                GeometryReader { frame in
                    let compact = frame.size.width < 560
                    if frame.size.height < 440 {
                        ScrollView { layout(item, compact: compact, height: 590) }
                    } else {
                        layout(item, compact: compact, height: frame.size.height)
                    }
                }
            } else {
                DeskEmpty(icon: "rectangle.on.rectangle", title: "Choose a presentation to edit",
                          action: "Return to Run", tapped: done)
            }
        }
        .environment(\.slideObjectMedia, store.service.media)
        .onChange(of: store.selectedItem?.slides.map(\.id)) { _, _ in dropPreview.clear() }
        .onDisappear { dropPreview.clear() }
        .foregroundStyle(Desk.primary)
        .background(Desk.canvas)

    }

    @ViewBuilder
    private func layout(_ item: ServiceItem, compact: Bool, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            header(item)
            DeskRule()
            if let slide = store.selectedSlide {
                let state = editor.selection(in: store)
                let selected = slide.objects.first { $0.id == state.objectID }
                let selection = Binding<String?>(get: { state.objectID }, set: { setEditor(["object_id": $0 ?? ""], slide: slide) })
                let inspector = Binding(get: { state.page }, set: { setEditor(["inspector": $0.rawValue], slide: slide) })
                insertBar(slide, compact: compact)
                StudioArtboard(slide: slide, media: store.media(for: slide), selection: selection,
                               animationPreview: state.previewID, edit: { inspector.wrappedValue = .format },
                               update: { id, fields in editObject(id, fields) },
                               move: { id, dx, dy in
                                   run("move_slide_objects", ["slide_id": slide.id, "object_ids": [id], "dx": dx, "dy": dy])
                               })
                    .deskMediaDrop(store: store, target: .background(slide.id))
                    .frame(maxHeight: .infinity)
                DeskRule()
                filmstrip(item, slide: slide, compact: compact)
                DeskRule()
                EditorInspector(store: store, item: item, slide: slide, selected: selected,
                                selection: selection, page: inspector,
                                arranging: Binding(get: { state.arranging }, set: { setEditor(["arranging": $0], slide: slide) }),
                                arrangeIDs: Binding(get: { state.arrangement }, set: { setEditor(["object_ids": $0.sorted()], slide: slide) }),
                                run: run, selectNew: selectNew)
                    .frame(height: min(compact ? 222 : 204, max(122, height * (compact ? 0.31 : 0.25))))
            } else {
                Spacer()
                DeskEmpty(icon: "rectangle.badge.plus", title: "Add the first slide to \(item.title)",
                          action: "Add slide", tapped: { addSlide(to: item) })
                Button("Paste slide") { run("paste_slide_from_clipboard", ["item_id": item.id]) }
                    .buttonStyle(DeskControl()).keyboardShortcut("v", modifiers: [.command, .shift])
                Spacer()
            }
            if let issue = editor.message {
                HStack {
                    Image(systemName: "exclamationmark.circle")
                    Text(issue).font(.callout)
                    Spacer()
                    Button { run("dismiss_editor_message", [:]) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).deskIcon("Dismiss editor message")
                }.padding(8).foregroundStyle(Desk.live).background(Desk.header)
            }
        }
        .frame(maxWidth: .infinity).frame(height: height)
    }

    private func header(_ item: ServiceItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: itemSymbol(item.kind))
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(itemTint(item.kind))
                .frame(width: 32, height: 32).background(itemTint(item.kind).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                if let slide = store.selectedSlide { Text(slide.label).font(.caption).foregroundStyle(Desk.secondary).lineLimit(1) }
            }
            Spacer(minLength: 3)
            Button { run("undo", [:]) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(EditorIconButton()).deskIcon("Undo edit").disabled(!store.canUndo)
            Button { run("redo", [:]) } label: { Image(systemName: "arrow.uturn.forward") }
                .buttonStyle(EditorIconButton()).deskIcon("Redo edit").disabled(!store.canRedo)
            Button(action: done) { Text("Done") }
                .buttonStyle(DeskControl(primary: true))
                .accessibilityElement(children: .ignore).accessibilityLabel("Done")
                .accessibilityAddTraits(.isButton).accessibilityAction { done() }
                .accessibilityIdentifier("finish-slide-editor")
        }.padding(.horizontal, 12).padding(.vertical, 7).background(Desk.header)
    }

    private func insertBar(_ slide: StudioSlide, compact: Bool) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: compact ? 8 : 13) {
                Menu {
                    if let item = store.selectedItem { slideActions(slide, item: item, shortcuts: true) }
                } label: { Label("Slide", systemImage: "rectangle.on.rectangle") }
                Button { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "text"]) }
                    label: { Label("Text", systemImage: "textformat") }
                    .accessibilityLabel("Add text box").accessibilityIdentifier("editor-add-text")
                Menu {
                    ForEach([SlideElementKind.rectangle, .ellipse], id: \.self) { type in
                        Button(type.rawValue.capitalized) {
                            selectNew("insert_slide_object", ["slide_id": slide.id, "kind": type.rawValue])
                        }
                    }
                } label: { Label("Shape", systemImage: "square.on.circle") }
                let photos = store.service.media.filter { !$0.isMovie }
                if photos.isEmpty {
                    PhotoImportButton(store: store, slideID: slide.id, usage: "object")
                } else {
                    Menu {
                        ForEach(photos) { asset in
                            Button(asset.name) { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "image", "media_id": asset.id]) }
                        }
                    } label: { Label("Image", systemImage: "photo") }
                }
                DeskRule(vertical: true).frame(height: 16)
                SlideMediaMenu(store: store, slide: slide, run: run)
                if let item = store.selectedItem {
                    Button { TransitionEditTarget.slide(item.id, slide.id).open(in: store) } label: {
                        Label("Transitions", systemImage: "circle.lefthalf.filled")
                    }.accessibilityIdentifier("editor-slide-transitions")
                }
                Button {
                    run("preview_slide_animations", ["slide_id": slide.id])
                } label: { Label("Preview", systemImage: "play") }
                    .accessibilityLabel("Preview slide animations")
            }
            .buttonStyle(.plain).menuStyle(.borderlessButton).fixedSize()
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14).frame(minHeight: compact ? 40 : 36)
        }.scrollIndicators(.hidden).frame(maxWidth: .infinity, alignment: .leading).background(Desk.panel)
    }

    private func filmstrip(_ item: ServiceItem, slide: StudioSlide, compact: Bool) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(item.slides.enumerated()), id: \.element.id) { index, cue in
                            let active = slide.id == cue.id
                            Button { run("select_slide", ["slide_id": cue.id]) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    SlideCanvas(slide: cue, media: store.media(for: cue), showTransparency: !cue.hasAssignedMedia)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(active ? Desk.accent : Desk.edge, lineWidth: active ? 2 : 1))
                                    HStack(spacing: 4) {
                                        Text("\(index + 1)").monospacedDigit().foregroundStyle(active ? Desk.accent : Desk.quiet)
                                        Text(cue.label).lineLimit(1).foregroundStyle(active ? Desk.primary : Desk.secondary)
                                    }.font(.system(size: 9, weight: .semibold))
                                }.frame(width: compact ? 69 : 86)
                            }
                            .id(cue.id).buttonStyle(.plain).deskIcon("Edit slide \(index + 1), \(cue.label)")
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .slideCopyPaste(store: store, item: item, slide: cue, report: { editor.message = $0 })
                            .deskSlideDrag(cue.id)
                            .contextMenu { slideActions(cue, item: item, shortcuts: false) }
                            .padding(.horizontal, 4)
                            .deskSlideDrop(store: store, item: item, index: index, axis: .horizontal, preview: dropPreview)
                        }
                    }.padding(.horizontal, 7).padding(.vertical, 7)
                }
                .scrollIndicators(.hidden)
                .onChange(of: slide.id, initial: true) { proxy.scrollTo(slide.id, anchor: .center) }
            }
            DeskRule(vertical: true)
            Button { addSlide(to: item) } label: { Image(systemName: "plus.rectangle.on.rectangle") }
                .buttonStyle(EditorIconButton()).padding(.horizontal, 4).deskIcon("Add slide to presentation")
                .accessibilityIdentifier("editor-new-slide")
        }.frame(height: compact ? 69 : 79).background(Desk.panel)
    }

    @ViewBuilder
    private func slideActions(_ slide: StudioSlide, item: ServiceItem, shortcuts: Bool) -> some View {
        let copy = Button("Copy slide") { run("copy_slide_to_clipboard", ["slide_id": slide.id]) }
        let paste = Button("Paste slide after this") { run("paste_slide_from_clipboard", ["item_id": item.id, "after_slide_id": slide.id]) }
        let duplicate = Button("Duplicate slide") { run("duplicate_slide", ["slide_id": slide.id]) }
        #if os(macOS)
        copy
        paste
        duplicate
        #else
        if shortcuts {
            copy.keyboardShortcut("c", modifiers: [.command, .shift])
            paste.keyboardShortcut("v", modifiers: [.command, .shift])
            duplicate.keyboardShortcut("d", modifiers: [.command, .shift])
        } else {
            copy
            paste
            duplicate
        }
        #endif
        Divider()
        Button("Slide transitions…") { TransitionEditTarget.slide(item.id, slide.id).open(in: store) }
        Button("Delete slide", role: .destructive) { run("delete_slide", ["slide_id": slide.id]) }
    }

    private func addSlide(to item: ServiceItem) {
        run("add_slide", ["item_id": item.id, "label": "Slide \(item.slides.count + 1)"])
        if let slide = store.selectedSlide { setEditor(["inspector": EditorInspectorPage.layers.rawValue], slide: slide) }
    }

    private func selectNew(_ command: String, _ fields: JSONRecord) {
        do {
            let result = try store.perform(command, fields)
            if let object = result["object_id"] as? String, let slide = store.selectedSlide {
                setEditor(["object_id": object, "inspector": EditorInspectorPage.format.rawValue], slide: slide)
            }
            editor.message = nil
        } catch { editor.message = error.localizedDescription }
    }

    private func setEditor(_ fields: JSONRecord, slide: StudioSlide) {
        run("set_slide_editor", fields.merging(["slide_id": slide.id]) { _, id in id })
    }

    private func editObject(_ id: String, _ fields: JSONRecord) {
        run("edit_slide_object", fields.merging(["object_id": id]) { _, incoming in incoming })
    }

    private func run(_ command: String, _ fields: JSONRecord) {
        do { try store.perform(command, fields); editor.message = nil }
        catch { editor.message = error.localizedDescription }
    }
}

struct EditorIconButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .frame(minWidth: 28, minHeight: 30).contentShape(Rectangle())
            .foregroundStyle(enabled ? Desk.secondary : Desk.quiet.opacity(0.5))
            .background(configuration.isPressed ? Desk.inset : Color.clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct SlideMediaMenu: View {
    @ObservedObject var store: StudioStore
    let slide: StudioSlide
    let run: DeskRun
    var body: some View {
        Menu {
            Button {
                run("clear_slide_media", ["slide_id": slide.id])
            } label: {
                if slide.hasAssignedMedia { Text("Keep playing media") }
                else { Label("Keep playing media", systemImage: "checkmark") }
            }
            Divider()
            ForEach(SlideTheme.allCases, id: \.self) { theme in
                Button {
                    run("edit_slide", ["slide_id": slide.id, "theme": theme.rawValue])
                } label: {
                    if slide.hasAssignedMedia && slide.theme == theme && slide.backgroundMediaID == nil { Label(theme.rawValue.capitalized, systemImage: "checkmark") }
                    else { Text(theme.rawValue.capitalized) }
                }
            }
            if !store.service.media.isEmpty {
                Divider()
                ForEach(store.service.media) { asset in
                    Button { run("set_slide_media", ["slide_id": slide.id, "media_id": asset.id]) } label: {
                        if slide.hasAssignedMedia && slide.backgroundMediaID == asset.id { Label(asset.name, systemImage: "checkmark") }
                        else { Text(asset.name) }
                    }
                }
            }
        } label: { Label("Slide media", systemImage: "photo.on.rectangle") }
        .help("Choose which media starts when this slide plays")
    }
}
