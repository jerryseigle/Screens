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
        .environment(\.linkedTextSource, LinkedTextSource(slideLabel: store.selectedSlide?.label, presentationTitle: store.selectedItem?.title,
                                                          serviceTitle: store.service.title, songCredits: store.selectedItem?.songCredits?.displayLine))
        .onChange(of: store.selectedItem?.slides.map(\.id)) { _, _ in dropPreview.clear() }
        .onDisappear { dropPreview.clear() }
        .foregroundStyle(Desk.primary)

    }

    @ViewBuilder
    private func layout(_ item: ServiceItem, compact: Bool, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            header(item)
            if let slide = store.selectedSlide {
                let state = editor.selection(in: store)
                let selected = slide.objects.first { $0.id == state.objectID }
                let selection = Binding<String?>(get: { state.objectID }, set: { setEditor(["object_id": $0 ?? ""], slide: slide) })
                let inspector = Binding(get: { state.page }, set: { setEditor(["inspector": $0.rawValue], slide: slide) })
                let margin: CGFloat = compact ? 8 : 12
                insertBar(slide, compact: compact).padding(.horizontal, margin)
                StudioArtboard(slide: slide, media: store.media(for: slide), selection: selection,
                               animationPreview: state.previewID, edit: { inspector.wrappedValue = .format },
                               update: { id, fields in editObject(id, fields) },
                               move: { id, dx, dy in
                                   run("drag_editor_object", ["slide_id": slide.id, "object_id": id, "dx": dx, "dy": dy])
                               })
                    .deskMediaDrop(store: store, target: .background(slide.id))
                    .frame(maxHeight: .infinity)
                filmstrip(item, slide: slide, compact: compact).padding(.horizontal, margin)
                EditorInspector(store: store, item: item, slide: slide, selected: selected,
                                selection: selection, page: inspector,
                                arranging: Binding(get: { state.arranging }, set: { setEditor(["arranging": $0], slide: slide) }),
                                arrangeIDs: Binding(get: { state.arrangement }, set: { setEditor(["object_ids": $0.sorted()], slide: slide) }),
                                run: run, selectNew: selectNew)
                    .frame(height: min(compact ? 226 : 212, max(126, height * (compact ? 0.31 : 0.26))))
                    .padding(.horizontal, margin).padding(.top, 8).padding(.bottom, compact ? 8 : Desk.panelInset)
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
                        .buttonStyle(DeskIconButton(size: 24, tint: Desk.live)).deskIcon("Dismiss editor message")
                }.padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5).foregroundStyle(Desk.live)
                    .background(Desk.live.opacity(0.13), in: Desk.rounded(10))
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity).frame(height: height)
    }

    private func header(_ item: ServiceItem) -> some View {
        HStack(spacing: 10) {
            DeskSymbolTile(symbol: itemSymbol(item.kind), tint: itemTint(item.kind), size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(Desk.font(size: 17, weight: .semibold)).tracking(-0.2).lineLimit(1)
                if let slide = store.selectedSlide { Text(slide.label).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).lineLimit(1) }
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
                .padding(.leading, 4)
        }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 10)
    }

    /// The insert tools float above the canvas they act on.
    private func insertBar(_ slide: StudioSlide, compact: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            insertTools(slide, compact: compact).deskGlass(in: Capsule())
            ScrollView(.horizontal) { insertTools(slide, compact: compact) }
                .scrollIndicators(.hidden).clipShape(Capsule()).deskGlass(in: Capsule())
        }
        .frame(maxWidth: .infinity)
    }

    private func insertTools(_ slide: StudioSlide, compact: Bool) -> some View {
        HStack(spacing: compact ? 2 : 4) {
            Menu {
                if let item = store.selectedItem { slideActions(slide, item: item, shortcuts: true) }
            } label: { Label("Slide", systemImage: "rectangle.on.rectangle") }
            Button { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "text"]) }
                label: { toolLabel("Text", "textformat") }
                .accessibilityLabel("Add text box").accessibilityIdentifier("editor-add-text")
            Menu {
                ForEach(ShapeChoice.allCases) { shape in
                    Button { selectNew("insert_slide_object", shape.fields.merging(["slide_id": slide.id]) { _, id in id }) } label: {
                        Label(shape.title, systemImage: shape.symbol)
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
            DeskRule(vertical: true).frame(height: 16).padding(.horizontal, 4)
            SlideMediaMenu(store: store, slide: slide, run: run)
            if let item = store.selectedItem {
                Button { TransitionEditTarget.slide(item.id, slide.id).open(in: store) } label: {
                    toolLabel("Transitions", "circle.lefthalf.filled")
                }.accessibilityIdentifier("editor-slide-transitions")
            }
            Button {
                run("preview_slide_animations", ["slide_id": slide.id])
            } label: { toolLabel("Preview", "play.fill") }
                .accessibilityLabel("Preview slide animations")
        }
        .buttonStyle(DeskRowButton(radius: 14)).menuStyle(.borderlessButton).fixedSize()
        .tint(Desk.primary)
        .font(Desk.font(size: 12, weight: .semibold))
        .padding(.horizontal, 8).frame(minHeight: compact ? 44 : 38)
    }

    private func toolLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).padding(.horizontal, 9).frame(height: 28)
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
                                        .deskPreviewFrame(ring: active ? Desk.accent : nil, emphasized: active, radius: min(Desk.slideRadius, 5))
                                    HStack(spacing: 4) {
                                        Text("\(index + 1)").monospacedDigit().foregroundStyle(active ? Desk.accent : Desk.quiet)
                                        Text(cue.label).lineLimit(1).foregroundStyle(active ? Desk.primary : Desk.secondary)
                                    }.font(Desk.font(size: 9.5, weight: .semibold))
                                }.frame(width: compact ? 69 : 88)
                            }
                            .id(cue.id).buttonStyle(DeskTileButton()).deskIcon("Edit slide \(index + 1), \(cue.label)")
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .slideCopyPaste(store: store, item: item, slide: cue, report: { editor.message = $0 })
                            .deskSlideDrag(cue.id)
                            .contextMenu { slideActions(cue, item: item, shortcuts: false) }
                            .padding(.horizontal, 5)
                            .deskSlideDrop(store: store, item: item, index: index, axis: .horizontal, preview: dropPreview)
                        }
                    }.padding(.horizontal, 9).padding(.vertical, 9)
                }
                .scrollIndicators(.hidden)
                .onChange(of: slide.id, initial: true) { proxy.scrollTo(slide.id, anchor: .center) }
            }
            DeskRule(vertical: true).padding(.vertical, 12)
            Button { addSlide(to: item) } label: { Image(systemName: "plus.rectangle.on.rectangle") }
                .buttonStyle(EditorIconButton()).padding(.horizontal, 8).deskIcon("Add slide to presentation")
                .accessibilityIdentifier("editor-new-slide")
        }
        .frame(height: compact ? 76 : 88)
        .clipShape(Desk.rounded(min(Desk.panelRadius, 14)))
        .deskGlass(in: Desk.rounded(min(Desk.panelRadius, 14)))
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
    func makeBody(configuration: Configuration) -> some View {
        DeskIconButton(size: 30).makeBody(configuration: configuration)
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
