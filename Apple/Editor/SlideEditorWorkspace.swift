import SwiftUI

/// A service item's slide editor stays in the same workspace as its service list and outputs.
struct SlideEditorWorkspace: View {
    @ObservedObject var store: StudioStore
    let done: () -> Void
    /// The operator window shows the bar in the live strip's place and the content in the center.
    var part = EditorPart.whole
    @ObservedObject private var editor = EditorWorkspaceState.shared
    /// The slide in the strip that has the keyboard.
    @FocusState private var focusedCue: String?
    @State private var dropPreview = SlideDropPreview()

    var body: some View {
        if part == .bar { bar } else { content }
    }

    /// Like ProPresenter's editor: the presentation, its add tools, the live pill, and Undo, Redo and Done.
    private var bar: some View {
        EditorBar(store: store, title: store.selectedItem?.title ?? "Edit", subtitle: store.selectedSlide?.label, run: run,
                  doneIdentifier: "finish-slide-editor", done: done) {
            if let slide = store.selectedSlide { insertTools(slide) }
        }
    }

    private var content: some View {
        Group {
            if let item = store.selectedItem {
                GeometryReader { frame in
                    if frame.size.height < 440 {
                        ScrollView { layout(item, height: 590) }
                    } else {
                        layout(item, height: frame.size.height)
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
    private func layout(_ item: ServiceItem, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            if part == .whole { bar.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 10) }
            if let slide = store.selectedSlide {
                let state = editor.selection(in: store)
                let selected = slide.objects.first { $0.id == state.objectID }
                let selection = Binding<String?>(get: { state.objectID }, set: {
                    CanvasTyping.releaseKeyboard()
                    setEditor(["object_id": $0 ?? ""], slide: slide)
                })
                let inspector = Binding(get: { state.page }, set: { setEditor(["inspector": $0.rawValue], slide: slide) })
                StudioArtboard(slide: slide, media: store.media(for: slide), target: ["slide_id": slide.id], selection: selection,
                               animationPreview: state.previewID, edit: { inspector.wrappedValue = .format }, run: run,
                               multiSelection: Binding(get: { state.arrangement }, set: { setEditor(["object_ids": $0.sorted()], slide: slide) }))
                    .frame(maxHeight: .infinity)
                filmstrip(item, slide: slide).padding(.horizontal, 12)
                EditorInspector(store: store, item: item, slide: slide, selected: selected,
                                selection: selection, page: inspector,
                                arranging: Binding(get: { state.arranging }, set: { setEditor(["arranging": $0], slide: slide) }),
                                arrangeIDs: Binding(get: { state.arrangement }, set: { setEditor(["object_ids": $0.sorted()], slide: slide) }),
                                run: run, selectNew: selectNew)
                    .frame(height: min(212, max(126, height * 0.26)))
                    .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, Desk.panelInset)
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

    /// The tools that add objects and act on the slide. They sit in the editor bar.
    private func insertTools(_ slide: StudioSlide) -> some View {
        HStack(spacing: 2) {
            // Slide-level actions stay icons so the tools that add objects keep their names.
            Menu {
                if let item = store.selectedItem { slideActions(slide, item: item, shortcuts: true) }
            } label: { Label("Slide", systemImage: "rectangle.on.rectangle") }
                .labelStyle(.iconOnly).help("Slide actions")
            Button { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "text"]) }
                label: { toolLabel("Text", "textformat") }
                .accessibilityLabel("Add text box").accessibilityIdentifier("editor-add-text")
            Menu {
                ForEach(ShapeChoice.allCases) { shape in
                    Button { selectNew("insert_slide_object", shape.fields.merging(["slide_id": slide.id]) { _, id in id }) } label: {
                        MenuPictureLabel(shape.title, picture: MenuPicture.shape(shape))
                    }
                }
            } label: { Label("Shape", systemImage: "square.on.circle") }
            let photos = store.service.media.filter { !$0.isMovie }
            if photos.isEmpty {
                PhotoImportButton(store: store, slideID: slide.id, usage: "object")
            } else {
                Menu {
                    ForEach(photos) { asset in
                        Button { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "image", "media_id": asset.id]) } label: {
                            MenuPictureLabel(asset.name, picture: MenuPicture.media(asset))
                        }
                    }
                    Divider()
                    Button { chooseFile(slide, usage: "object") } label: { MenuPictureLabel("Import image…", systemImage: "square.and.arrow.down") }
                } label: { Label("Image", systemImage: "photo") }
            }
            let videos = store.service.media.filter(\.isMovie)
            Menu {
                ForEach(videos) { asset in
                    Button { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "video", "media_id": asset.id]) } label: {
                        MenuPictureLabel(asset.name, picture: MenuPicture.media(asset))
                    }
                }
                if !videos.isEmpty { Divider() }
                Button { chooseFile(slide, usage: "video_object") } label: { MenuPictureLabel("Import video…", systemImage: "square.and.arrow.down") }
            } label: { Label("Video", systemImage: "film") }
                .accessibilityIdentifier("editor-add-video")
            LiveVideoMenu { input in
                selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "video_input", "video_input_id": input])
            }
            PenToolButton(run: run)
            Button { selectNew("insert_slide_object", ["slide_id": slide.id, "kind": "web"]) } label: { toolLabel("Web", "globe") }
                .accessibilityLabel("Add web page").accessibilityIdentifier("editor-add-web")
            DeskRule(vertical: true).frame(height: 16).padding(.horizontal, 4)
            Group {
                SlideMediaMenu(store: store, slide: slide, run: run)
                if let item = store.selectedItem {
                    Button { TransitionEditTarget.slide(item.id, slide.id).open(in: store) } label: {
                        toolLabel("Transitions", "circle.lefthalf.filled")
                    }.accessibilityIdentifier("editor-slide-transitions").help("Slide transitions")
                }
                Button {
                    run("preview_slide_animations", ["slide_id": slide.id])
                } label: { toolLabel("Preview", "play.fill") }
                    .accessibilityLabel("Preview slide animations").help("Preview the slide's animations")
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(DeskRowButton(radius: 14)).macMenuStyle().fixedSize()
        .tint(Desk.primary)
        .font(Desk.font(size: 12, weight: .semibold))
        .padding(.horizontal, 6)
    }

    private func toolLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).padding(.horizontal, 9).frame(height: 28)
    }

    private func filmstrip(_ item: ServiceItem, slide: StudioSlide) -> some View {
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
                                }.frame(width: 88)
                            }
                            .id(cue.id).buttonStyle(DeskTileButton()).deskIcon("Edit slide \(index + 1), \(cue.label)")
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .focused($focusedCue, equals: cue.id)
                            .slideCopyPaste(store: store, item: item, slide: cue, report: { editor.message = $0 })
                            .deskSlideDrag(cue.id)
                            .contextMenu { slideActions(cue, item: item, shortcuts: false) }
                            .padding(.horizontal, 5)
                            .deskSlideDrop(store: store, item: item, index: index, axis: .horizontal, preview: dropPreview)
                        }
                    }
                    .deskSlideSettle(item: item, preview: dropPreview)
                    .padding(.horizontal, 9).padding(.vertical, 9)
                }
                .scrollIndicators(.hidden)
                .onChange(of: focusedCue) { EditorKeys.shared.slideHasKeys = focusedCue != nil }
                .onDisappear { EditorKeys.shared.slideHasKeys = false }
                .onChange(of: slide.id, initial: true) { proxy.scrollTo(slide.id, anchor: .center) }
            }
            DeskRule(vertical: true).padding(.vertical, 12)
            Button { addSlide(to: item) } label: { Image(systemName: "plus.rectangle.on.rectangle") }
                .buttonStyle(EditorIconButton()).padding(.horizontal, 8).deskIcon("Add slide to presentation")
                .accessibilityIdentifier("editor-new-slide")
        }
        .frame(height: 88)
        .clipShape(Desk.rounded(min(Desk.panelRadius, 14)))
        .deskGlass(in: Desk.rounded(min(Desk.panelRadius, 14)))
    }

    @ViewBuilder
    private func slideActions(_ slide: StudioSlide, item: ServiceItem, shortcuts: Bool) -> some View {
        let copy = Button { run("copy_slide_to_clipboard", ["slide_id": slide.id]) } label: { MenuPictureLabel("Copy slide", systemImage: "doc.on.doc") }
        let paste = Button { run("paste_slide_from_clipboard", ["item_id": item.id, "after_slide_id": slide.id]) } label: {
            MenuPictureLabel("Paste slide after this", systemImage: "doc.on.clipboard")
        }
        let duplicate = Button { run("duplicate_slide", ["slide_id": slide.id]) } label: { MenuPictureLabel("Duplicate slide", systemImage: "plus.square.on.square") }
        copy
        paste
        duplicate
        Divider()
        Button { TransitionEditTarget.slide(item.id, slide.id).open(in: store) } label: { MenuPictureLabel("Slide transitions…", systemImage: "circle.lefthalf.filled") }
        Button(role: .destructive) { run("delete_slide", ["slide_id": slide.id]) } label: { MenuPictureLabel("Delete slide", systemImage: "trash") }
    }

    private func addSlide(to item: ServiceItem) {
        run("add_slide", ["item_id": item.id, "label": "Slide \(item.slides.count + 1)"])
        if let slide = store.selectedSlide { setEditor(["inspector": EditorInspectorPage.layers.rawValue], slide: slide) }
    }

    /// Opens the file chooser that imports a photo or video and places it on the slide.
    private func chooseFile(_ slide: StudioSlide, usage: String) {
        do { try store.perform("choose_slide_image", ["slide_id": slide.id, "usage": usage]) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private func selectNew(_ command: String, _ fields: JSONRecord) {
        do {
            let result = try store.perform(command, fields)
            CanvasTyping.releaseKeyboard()
            if let object = result["object_id"] as? String, let slide = store.selectedSlide {
                setEditor(["object_id": object, "inspector": EditorInspectorPage.format.rawValue], slide: slide)
            }
            editor.message = nil
        } catch { editor.message = error.localizedDescription }
    }

    private func setEditor(_ fields: JSONRecord, slide: StudioSlide) {
        run("set_slide_editor", fields.merging(["slide_id": slide.id]) { _, id in id })
    }

    private func run(_ command: String, _ fields: JSONRecord) {
        do { try store.perform(command, fields); editor.message = nil }
        catch { editor.message = error.localizedDescription }
    }
}

/// Brings the Display panel back beside an editor, or hides it again so the canvas has the room.
struct EditorDisplaysToggle: View {
    let run: DeskRun
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var panel = DisplayPanelWindow.shared

    var body: some View {
        // A detached panel stays in its own window while editing, so there is nothing to bring back.
        if !panel.detached { toggle }
    }

    @ViewBuilder private var toggle: some View {
        let visible = navigation.showsDisplays
        Button { run("set_editor_display_panel", ["visible": !visible]) } label: { Image(systemName: "sidebar.trailing") }
            .buttonStyle(DeskIconButton(size: 30, active: visible))
            .deskIcon(visible ? "Hide the Display panel while editing" : "Show the Display panel while editing")
            .accessibilityIdentifier("editor-display-panel")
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
            MenuCheckChoice(title: "Keep playing media", checked: !slide.hasAssignedMedia) {
                run("clear_slide_media", ["slide_id": slide.id])
            }
            Divider()
            ForEach(SlideTheme.allCases, id: \.self) { theme in
                MenuCheckChoice(title: theme.rawValue.capitalized, picture: MenuPicture.design(theme),
                                checked: slide.hasAssignedMedia && slide.theme == theme && slide.backgroundMediaID == nil) {
                    run("edit_slide", ["slide_id": slide.id, "theme": theme.rawValue])
                }
            }
            if !store.service.media.isEmpty {
                Divider()
                ForEach(store.service.media) { asset in
                    MenuCheckChoice(title: asset.name, picture: MenuPicture.media(asset),
                                    checked: slide.hasAssignedMedia && slide.backgroundMediaID == asset.id) {
                        run("set_slide_media", ["slide_id": slide.id, "media_id": asset.id])
                    }
                }
            }
        } label: { Label("Slide media", systemImage: "photo.on.rectangle") }
        .help("Choose which media starts when this slide plays")
    }
}
