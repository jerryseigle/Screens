import SwiftUI

/// The theme editor. A gallery's layouts and the selected layout's objects are listed on the left,
/// the canvas is in the middle and the inspector is on the right.
struct ThemeEditorWorkspace: View {
    @ObservedObject var store: StudioStore
    let done: () -> Void
    /// The operator window shows the bar in the live strip's place and the content in the center.
    var part = EditorPart.whole
    @ObservedObject private var canvas = EditorCanvasOptions.shared
    @ObservedObject private var themeSelection = ThemeSelection.shared

    private var gallery: PresentationThemeGallery? {
        store.session.availableThemeGalleries.first { $0.id == store.editedThemeGalleryID }
    }
    /// The stage designer is this editor showing the Stage layouts gallery, with stage tools in place of theme ones.
    private var stageMode: Bool { store.editedThemeGalleryID == ShowGalleries.stage.id }

    var body: some View {
        if part == .bar { bar } else { content }
    }

    /// The layout being edited, its add tools, the live pill, and Undo, Redo and Done.
    private var bar: some View {
        EditorBar(store: store, title: stageMode ? "Stage Designer" : "Theme Editor",
                  subtitle: (stageMode ? [store.selectedPresentationTheme?.name] : [gallery?.name, store.selectedPresentationTheme?.name]).compactMap { $0 }.joined(separator: " · "),
                  run: run, doneIdentifier: "finish-theme-editor", done: done) {
            if let theme = store.selectedPresentationTheme {
                if stageMode { StageElementsMenu(store: store, theme: theme, run: run).disabled(store.themeEditorPreview) }
                addTools(theme)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if part == .whole { bar.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 10) }
            if let gallery {
                GeometryReader { area in
                    let layouts = store.presentationThemes(in: gallery.id)
                    let theme = store.selectedPresentationTheme
                    let wide = area.size.width >= 700
                    let margin: CGFloat = wide ? 12 : 8
                    Group {
                        if wide {
                            HStack(alignment: .top, spacing: 10) {
                                rail(gallery, layouts: layouts, theme: theme).frame(width: 168)
                                canvasColumn(gallery, theme: theme)
                                inspector(gallery, theme: theme).frame(width: 252)
                            }
                        } else {
                            VStack(spacing: 10) {
                                HStack(alignment: .top, spacing: 10) {
                                    rail(gallery, layouts: layouts, theme: theme).frame(width: min(140, area.size.width * 0.34))
                                    canvasColumn(gallery, theme: theme)
                                }
                                inspector(gallery, theme: theme).frame(height: min(250, area.size.height * 0.38))
                            }
                        }
                    }
                    .padding(.horizontal, margin).padding(.bottom, wide ? Desk.panelInset : 8)
                }
            }
        }
        .foregroundStyle(Desk.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("theme-editor")
    }

    // MARK: Layouts and objects

    private func rail(_ gallery: PresentationThemeGallery, layouts: [PresentationTheme], theme: PresentationTheme?) -> some View {
        VStack(spacing: 0) {
            if stageMode {
                StageLayoutsHeader(store: store, run: run).frame(height: 36)
            } else {
            HStack(spacing: 2) {
                Menu {
                    ForEach(store.presentationThemeGalleries) { choice in
                        MenuCheckChoice(title: choice.name, checked: choice.id == gallery.id) {
                            run("open_theme_gallery", ["gallery_id": choice.id])
                        }
                    }
                    Divider()
                    Button("New Gallery") { run("create_theme_gallery", ["name": store.unusedThemeGalleryName("New gallery")]) }
                } label: {
                    HStack(spacing: 4) {
                        Text(gallery.name).font(Desk.font(size: 12, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 8.5, weight: .bold)).foregroundStyle(Desk.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .deskIcon("Gallery shown in the theme editor")
                .accessibilityValue(gallery.name)
                .accessibilityIdentifier("theme-editor-gallery")
                Menu {
                    Button("New Layout") { createLayout(in: gallery) }
                    if let slide = store.selectedSlide {
                        Button("New Layout from Selected Slide") { createLayout(in: gallery, from: slide) }
                    }
                } label: { Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .macMenuStyle().menuIndicator(.hidden).fixedSize().tint(Desk.primary)
                    .deskIcon("New layout")
                    .accessibilityIdentifier("theme-editor-new-layout")
            }
            .padding(.leading, 11).padding(.trailing, 4).frame(height: 36)
            }
            DeskRule()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(layouts.enumerated()), id: \.element.id) { index, layout in
                            layoutRow(layout, number: index + 1, chosen: layout.id == theme?.id, in: gallery)
                        }
                    }.padding(6)
                }
                .onChange(of: theme?.id, initial: true) { if let id = theme?.id { proxy.scrollTo(id) } }
            }
            .accessibilityIdentifier("theme-library")
            if let theme {
                DeskRule()
                objects(of: theme)
            }
        }
        .modifier(EditorPane())
    }

    private func layoutRow(_ layout: PresentationTheme, number: Int, chosen: Bool, in gallery: PresentationThemeGallery) -> some View {
        Button { select(layout.id) } label: {
            VStack(alignment: .leading, spacing: 5) {
                ThemeLayoutArtwork(store: store, theme: layout)
                    .deskPreviewFrame(ring: chosen ? Desk.accent : nil, emphasized: chosen, radius: min(Desk.slideRadius, 6))
                HStack(spacing: 4) {
                    Text("\(number).").monospacedDigit().foregroundStyle(chosen ? Desk.accent : Desk.quiet)
                    Text(layout.name).lineLimit(1).foregroundStyle(chosen ? Desk.primary : Desk.secondary)
                }.font(Desk.font(size: 10.5, weight: chosen ? .semibold : .medium))
                if stageMode { StageLayoutScreens(store: store, layout: layout) }
            }
            .padding(6).contentShape(Rectangle())
        }
        .id(layout.id)
        .buttonStyle(DeskRowButton(selected: chosen, radius: 10))
        .accessibilityLabel(layout.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .contextMenu { layoutActions(layout, in: gallery) }
    }

    @ViewBuilder private func layoutActions(_ layout: PresentationTheme, in gallery: PresentationThemeGallery) -> some View {
        if stageMode {
            Button("Duplicate") { run("create_stage_layout", ["design": "copy", "copy_layout_id": layout.id]) }
            Divider()
            Button("Delete Layout…", role: .destructive) {
                run("request_operator_removal", ["kind": "theme_layout", "target_id": layout.id])
            }
        } else {
        Button("Duplicate") {
            run("create_presentation_theme", ["gallery_id": gallery.id, "copy_theme_id": layout.id,
                                              "name": store.unusedThemeName(layout.name + " copy")])
        }
        Menu("Move to Gallery") {
            ForEach(store.presentationThemeGalleries.filter { $0.id != gallery.id }) { destination in
                Button(destination.name) { run("move_presentation_theme", ["theme_id": layout.id, "gallery_id": destination.id]) }
            }
        }.disabled(store.presentationThemeGalleries.count < 2)
        Divider()
        Button("Delete Layout…", role: .destructive) {
            run("request_operator_removal", ["kind": "theme_layout", "target_id": layout.id])
        }
        }
    }

    private func objects(of theme: PresentationTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Objects").font(Desk.font(size: 11.5, weight: .semibold))
                .padding(.horizontal, 11).frame(height: 30)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(theme.elements.sorted { $0.z > $1.z }) { element in
                        let chosen = element.id == store.selectedThemeElement?.id
                        HStack(spacing: 2) {
                            Button { select(theme.id, element: element.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: element.editorSymbol).frame(width: 16).foregroundStyle(Desk.accent)
                                    Text(element.editorName(media: theme.media)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Select " + element.editorName(media: theme.media))
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                            Button { edit(theme, element, ["hidden": element.hidden != true]) } label: {
                                Image(systemName: element.hidden == true ? "eye.slash" : "eye")
                            }
                            .buttonStyle(DeskIconButton(size: 24)).deskIcon(element.hidden == true ? "Show object" : "Hide object")
                        }
                        .font(Desk.font(size: 11.5, weight: .medium)).padding(.leading, 8).padding(.trailing, 2).frame(minHeight: 28)
                        .background(chosen ? Desk.selected : Color.clear, in: Desk.rounded(7))
                        .contextMenu {
                            Button("Remove Object", role: .destructive) {
                                run("remove_theme_element", ["theme_id": theme.id, "element_id": element.id])
                            }
                        }
                    }
                }.padding(.horizontal, 6).padding(.bottom, 6)
            }
            .frame(height: min(150, CGFloat(max(1, theme.elements.count)) * 30 + 6))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("theme-objects")
    }

    // MARK: Canvas

    @ViewBuilder
    private func canvasColumn(_ gallery: PresentationThemeGallery, theme: PresentationTheme?) -> some View {
        if let theme {
            VStack(spacing: 8) {
                Group {
                    if store.themeEditorPreview, stageMode {
                        StageLayoutPreview(store: store, layout: theme)
                    } else if store.themeEditorPreview {
                        GeometryReader { space in
                            let width = max(1, min(space.size.width - 32, (space.size.height - 36) * 16 / 9))
                            SlideCanvas(slide: theme.previewSlide(using: store.selectedSlide),
                                        media: store.selectedSlide.flatMap { store.media(for: $0) }, showTransparency: true)
                                .frame(width: width, height: width * 9 / 16)
                                .background(.black)
                                .overlay { Rectangle().strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
                                .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        artboard(theme)
                    }
                }
                .environment(\.slideObjectMedia, theme.media + store.service.media)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                statusBar(theme)
            }
            .id(theme.id)
        } else if stageMode {
            StageStarterPicker(run: run)
        } else {
            DeskEmpty(icon: "square.stack.3d.up", title: "No layouts in \(gallery.name)",
                      action: "New Layout", tapped: { createLayout(in: gallery) })
        }
    }

    /// The tools that add an object to the layout. They sit in the editor bar.
    private func addTools(_ theme: PresentationTheme) -> some View {
        HStack(spacing: 2) {
            Button { run("add_theme_element", ["theme_id": theme.id, "kind": "text"]) } label: {
                Label("Text", systemImage: "textformat").padding(.horizontal, 9).frame(height: 28)
            }
            .accessibilityLabel("Add text slot").accessibilityIdentifier("theme-add-text")
            Menu {
                ForEach(ShapeChoice.allCases) { shape in
                    Button { run("add_theme_element", shape.fields.merging(["theme_id": theme.id]) { _, id in id }) } label: {
                        MenuPictureLabel(shape.title, picture: MenuPicture.shape(shape))
                    }
                }
            } label: { Label("Shape", systemImage: "square.on.circle") }
            Menu {
                ForEach(availableImages(theme)) { image in
                    Button { run("add_theme_element", ["theme_id": theme.id, "kind": "image", "media_id": image.id]) } label: {
                        MenuPictureLabel(image.name, picture: MenuPicture.media(image))
                    }
                }
            } label: { Label("Image", systemImage: "photo") }
                .disabled(availableImages(theme).isEmpty)
                .help(availableImages(theme).isEmpty ? "Add an image to the Media bin to place it in a layout" : "Add an image")
            Menu {
                ForEach(availableVideos(theme)) { video in
                    Button { run("add_theme_element", ["theme_id": theme.id, "kind": "video", "media_id": video.id]) } label: {
                        MenuPictureLabel(video.name, picture: MenuPicture.media(video))
                    }
                }
            } label: { Label("Video", systemImage: "film") }
                .disabled(availableVideos(theme).isEmpty)
                .help(availableVideos(theme).isEmpty ? "Add a video to the Media bin to place it in a layout" : "Add a video")
            LiveVideoMenu { input in run("add_theme_element", ["theme_id": theme.id, "kind": "video_input", "video_input_id": input]) }
            PenToolButton(run: run)
            Button { run("add_theme_element", ["theme_id": theme.id, "kind": "web"]) } label: {
                Label("Web", systemImage: "globe").padding(.horizontal, 9).frame(height: 28)
            }.accessibilityLabel("Add web page")
        }
        .buttonStyle(DeskRowButton(radius: 14)).macMenuStyle().fixedSize()
        .tint(Desk.primary)
        .font(Desk.font(size: 12, weight: .semibold))
        .padding(.horizontal, 6)
        .disabled(store.themeEditorPreview)
    }

    private func artboard(_ theme: PresentationTheme) -> some View {
        StudioArtboard(slide: theme.editorSlide, media: nil, target: ["theme_id": theme.id], selection: Binding(get: { store.selectedThemeElement?.id }, set: {
            if let id = $0 { select(theme.id, element: id) } else { run("select_objects", ["object_ids": [String]()]) }
        }), animationPreview: nil, edit: {}, run: run,
                       multiSelection: Binding(get: { themeSelection.elements(in: theme) }, set: {
            run("set_theme_editor_selection", ["theme_id": theme.id, "element_ids": $0.sorted()])
        }))
    }

    /// The selected object's place in canvas pixels (1920 × 1080, or a stage layout's own size), and the switch between layout and preview.
    private func statusBar(_ theme: PresentationTheme) -> some View {
        let element = store.selectedThemeElement
        func reading(_ name: String, _ value: Double?) -> some View {
            HStack(spacing: 3) {
                Text(name + ":").foregroundStyle(Desk.quiet)
                Text(value.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–").foregroundStyle(Desk.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        return HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    reading("X", element.map { $0.x * theme.canvasSize.width })
                    reading("Y", element.map { $0.y * theme.canvasSize.height })
                    reading("W", element.map { $0.boxWidth * theme.canvasSize.width })
                    reading("H", element.map { $0.boxHeight * theme.canvasSize.height })
                }
                HStack(spacing: 12) {
                    reading("X", element.map { $0.x * theme.canvasSize.width })
                    reading("Y", element.map { $0.y * theme.canvasSize.height })
                }
                EmptyView()
            }
            .font(Desk.font(size: 11, weight: .medium)).monospacedDigit()
            Spacer(minLength: 0)
            if store.themeEditorPreview, let slide = store.selectedSlide {
                Text(slide.label).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1)
            }
            HStack(spacing: 0) {
                canvasToggle("grid", "Show grid", canvas.showsGrid) { run("set_editor_canvas", ["show_grid": !canvas.showsGrid]) }
                canvasToggle("dot.squareshape.split.2x2", "Snap to grid", canvas.snaps) { run("set_editor_canvas", ["snap": !canvas.snaps]) }
                guidesMenu
            }
            HStack(spacing: 2) {
                DeskTab(title: "Layout", active: !store.themeEditorPreview, identifier: "theme-canvas-layout") {
                    run("set_theme_editor_mode", ["mode": "layout"])
                }
                DeskTab(title: "Preview", active: store.themeEditorPreview, identifier: "theme-canvas-preview") {
                    run("set_theme_editor_mode", ["mode": "preview"])
                }
            }.deskTabTrack()
        }
        .padding(.leading, 14).padding(.trailing, 5).frame(height: 38)
        .deskGlass(in: Desk.rounded(min(Desk.panelRadius, 14)))
    }

    // MARK: Inspector

    private func inspector(_ gallery: PresentationThemeGallery, theme: PresentationTheme?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !stageMode {
                    section("Gallery", trailing: { galleryMenu(gallery) }) {
                        EditorWritingField(name: "Gallery name", value: gallery.name) {
                            run("rename_theme_gallery", ["gallery_id": gallery.id, "name": $0])
                        }.id(gallery.id)
                    }
                }
                if let theme {
                    if !stageMode { DeskRule() }
                    section("Layout", trailing: { layoutMenu(theme, in: gallery) }) {
                        EditorWritingField(name: "Layout name", value: theme.name) {
                            run("update_presentation_theme", ["theme_id": theme.id, "name": $0])
                        }.id(theme.id)
                        SlideBackgroundRow(color: theme.backgroundColor, opacity: theme.backgroundOpacity) { fields in
                            run("update_presentation_theme", fields.merging(["theme_id": theme.id]) { _, id in id })
                        }
                        if stageMode {
                            StageLayoutSizeRow(store: store, layout: theme, run: run)
                            StageShownOn(store: store, layout: theme, run: run)
                        } else {
                        mediaAction(theme)
                        VStack(alignment: .leading, spacing: 6) {
                            caption("Apply to")
                            HStack(spacing: 6) {
                                Button("Selected Slide") {
                                    if let slide = store.selectedSlide {
                                        run("apply_presentation_theme", ["theme_id": theme.id, "slide_id": slide.id])
                                    }
                                }.disabled(store.selectedSlide == nil)
                                Button("All Slides") {
                                    if let item = store.selectedItem {
                                        run("apply_presentation_theme", ["theme_id": theme.id, "item_id": item.id])
                                    }
                                }.disabled(store.selectedItem?.slides.isEmpty != false)
                            }.buttonStyle(DeskControl())
                        }
                        }
                    }
                    if let element = store.selectedThemeElement {
                        DeskRule()
                        objectSections(theme, element).id(element.id)
                    }
                }
            }
            .padding(12)
        }
        .modifier(EditorPane())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("theme-inspector")
    }

    @ViewBuilder private func objectSections(_ theme: PresentationTheme, _ element: SlideObject) -> some View {
        let change: (JSONRecord) -> Void = { edit(theme, element, $0) }
        section("Shape") {
            if element.elementKind.showsMedia {
                let video = element.elementKind == .video
                Picker(video ? "Video" : "Image", selection: Binding(get: { element.mediaID ?? "" }, set: { change(["media_id": $0]) })) {
                    ForEach(video ? availableVideos(theme) : availableImages(theme)) { asset in Text(asset.name).tag(asset.id) }
                }.labelsHidden()
            }
            let canvas = theme.canvasSize
            row("Position") {
                NumberBox(caption: "X", value: element.x * canvas.width, title: "Horizontal position") { change(["x": $0 / canvas.width]) }
                NumberBox(caption: "Y", value: element.y * canvas.height, title: "Vertical position") { change(["y": $0 / canvas.height]) }
            }
            row("Size") {
                NumberBox(caption: "W", value: element.boxWidth * canvas.width, title: "Object width") { change(["width": $0 / canvas.width]) }
                NumberBox(caption: "H", value: element.boxHeight * canvas.height, title: "Object height") { change(["height": $0 / canvas.height]) }
            }
            row("Rotation") {
                NumberBox(caption: "°", value: element.angle ?? 0, title: "Rotation") { change(["angle": $0]) }
            }
            row("Opacity") {
                NumberBox(caption: "%", value: (element.opacity ?? 1) * 100, title: "Opacity") { change(["opacity": $0 / 100]) }
            }
            row("Depth") {
                Stepper(String(element.z), value: Binding(get: { element.z }, set: { change(["z": $0]) }), in: -10_000...10_000)
                    .fixedSize().accessibilityLabel("Depth")
            }
            row("Visible") {
                Toggle("Visible", isOn: Binding(get: { element.hidden != true }, set: { change(["hidden": !$0]) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            ObjectStyleControls(object: element, sections: [.shape], showsHeadings: false, siblings: theme.elements, apply: change)
        }
        if element.elementKind.showsSource {
            section(element.elementKind == .videoInput ? "Live video" : element.elementKind == .web ? "Web page" : "Media") {
                ObjectStyleControls(object: element, sections: [.media], showsHeadings: false, apply: change)
            }
        }
        if element.elementKind == .text {
            DeskRule()
            section("Text") {
                EditorWritingField(name: "Text slot name", value: element.text) { change(["text": $0]) }
                row("Font") {
                    Menu {
                        ForEach(SlideTypeface.allCases, id: \.self) { typeface in
                            Button(typeface.rawValue.capitalized) { change(["typeface": typeface.rawValue]) }
                        }
                        Menu("Installed Fonts") {
                            ForEach(SlideFonts.families, id: \.self) { family in
                                Button(family) { change(["font_family": family]) }
                            }
                        }
                    } label: {
                        Text(element.fontFamily ?? (element.typeface ?? .sans).rawValue.capitalized).lineLimit(1)
                    }.deskIcon("Choose typeface")
                }
                row("Weight") {
                    Picker("Weight", selection: Binding(get: { element.effectiveWeight },
                                                        set: { change(["weight": $0.rawValue]) })) {
                        ForEach(SlideFontWeight.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.labelsHidden()
                }
                row("Size") {
                    NumberBox(caption: "pt", value: element.fontSize, title: "Font size") { change(["font_size": $0]) }
                }
                row("Align") {
                    EditorAlignmentPicker(value: element.alignment ?? .center) { change(["alignment": $0.rawValue]) }
                }
                row("Color") { EditorColorWell(title: "Text color", hex: element.color, showsTitle: false) { change(["color": $0]) } }
                ObjectStyleControls(object: element, sections: [.text], showsHeadings: false, apply: change)
            }
        }
        DeskRule()
        section("Build") {
            row("Entrance") {
                Picker("Entrance", selection: Binding(get: { element.animation }, set: { change(["animation": $0.rawValue]) })) {
                    ForEach(TextAnimation.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.labelsHidden()
            }
            if element.animation != .none {
                row("Duration") {
                    NumberBox(caption: "s", value: element.duration, title: "Animation duration") { change(["duration": $0]) }
                }
            }
            ObjectStyleControls(object: element, sections: [.build], showsHeadings: false, apply: change)
        }
        DeskRule()
        ObjectStyleClipboard(store: store, target: ["theme_id": theme.id, "element_id": element.id], run: run)
        Button("Remove Object", role: .destructive) {
            run("remove_theme_element", ["theme_id": theme.id, "element_id": element.id])
        }.buttonStyle(DeskControl())
    }

    /// The Media a formatted slide starts when media actions are applied with the layout.
    private func mediaAction(_ theme: PresentationTheme) -> some View {
        let current = theme.mediaActionDesign.map { $0.rawValue.capitalized }
            ?? theme.mediaActionAssetID.flatMap { id in (theme.media + store.service.media).first { $0.id == id }?.name } ?? "None"
        return row("Media") {
            Menu {
                Button("None") { run("update_presentation_theme", ["theme_id": theme.id, "media_action": ""]) }
                Section("Built-in designs") {
                    ForEach(SlideTheme.allCases, id: \.self) { design in
                        Button { run("update_presentation_theme", ["theme_id": theme.id, "media_action": "theme:" + design.rawValue]) } label: {
                            MenuPictureLabel(design.rawValue.capitalized, picture: MenuPicture.design(design))
                        }
                    }
                }
                if !store.service.media.isEmpty {
                    Section("Media library") {
                        ForEach(store.service.media) { asset in
                            Button { run("update_presentation_theme", ["theme_id": theme.id, "media_action": asset.id]) } label: {
                                MenuPictureLabel(asset.name, picture: MenuPicture.media(asset))
                            }
                        }
                    }
                }
            } label: { Text(current).lineLimit(1) }
            .fixedSize().deskIcon("Media action")
        }
    }

    /// Alignment guide options, like the guide options in ProPresenter's editor status bar. Each one is also in the Edit menu.
    private var guidesMenu: some View {
        Menu {
            Toggle("Show Alignment Guides", isOn: canvasSetting("show_guides", canvas.showsGuides))
            Divider()
            Toggle("Line Up Centers", isOn: canvasSetting("center_guides", canvas.centerGuides)).disabled(!canvas.showsGuides)
            Toggle("Line Up Edges", isOn: canvasSetting("edge_guides", canvas.edgeGuides)).disabled(!canvas.showsGuides)
            Toggle("Show Equal Spacing", isOn: canvasSetting("spacing_guides", canvas.spacingGuides)).disabled(!canvas.showsGuides)
            Toggle("Show Matching Sizes", isOn: canvasSetting("size_guides", canvas.sizeGuides)).disabled(!canvas.showsGuides)
            Divider()
            Toggle("Show Theme Guides", isOn: canvasSetting("show_theme_guides", canvas.showsThemeGuides))
        } label: {
            Image(systemName: "plus.viewfinder")
        }
        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
        .buttonStyle(DeskIconButton(size: 26, active: canvas.showsGuides))
        .deskIcon("Alignment guides. Hold Command while dragging to place an object freely.")
        .accessibilityAddTraits(canvas.showsGuides ? .isSelected : [])
    }

    private func canvasSetting(_ name: String, _ value: Bool) -> Binding<Bool> {
        Binding(get: { value }, set: { run("set_editor_canvas", [name: $0]) })
    }

    private func canvasToggle(_ symbol: String, _ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(DeskIconButton(size: 26, active: on)).deskIcon(title)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func galleryMenu(_ gallery: PresentationThemeGallery) -> some View {
        optionsMenu("Options for " + gallery.name) {
            if let index = store.presentationThemeGalleries.firstIndex(where: { $0.id == gallery.id }) {
                Button("Move Gallery Earlier") { run("move_theme_gallery", ["gallery_id": gallery.id, "index": index - 1]) }
                    .disabled(index == 0)
                Button("Move Gallery Later") { run("move_theme_gallery", ["gallery_id": gallery.id, "index": index + 1]) }
                    .disabled(index + 1 == store.presentationThemeGalleries.count)
                Divider()
            }
            Button("Delete Gallery…", role: .destructive) {
                run("request_operator_removal", ["kind": "theme_gallery", "target_id": gallery.id])
            }.disabled(gallery.id == PresentationThemeGallery.defaultID)
        }
    }

    private func layoutMenu(_ theme: PresentationTheme, in gallery: PresentationThemeGallery) -> some View {
        optionsMenu("Options for " + theme.name) { layoutActions(theme, in: gallery) }
    }

    private func optionsMenu<Items: View>(_ label: String, @ViewBuilder items: () -> Items) -> some View {
        Menu(content: items) {
            Image(systemName: "ellipsis").frame(width: 24, height: 20).contentShape(Rectangle())
        }
        .macMenuStyle().menuIndicator(.hidden).fixedSize().tint(Desk.secondary)
        .deskIcon(label)
    }

    private func section<Content: View, Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing,
                                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(Desk.font(size: 12.5, weight: .semibold))
                Spacer(minLength: 4)
                trailing()
            }
            content()
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        section(title, trailing: { EmptyView() }, content: content)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(Desk.font(size: 11, weight: .semibold)).foregroundStyle(Desk.secondary)
    }

    private func row<Controls: View>(_ label: String, @ViewBuilder controls: () -> Controls) -> some View {
        HStack(spacing: 6) {
            caption(label).frame(width: 72, alignment: .leading)
            controls()
            Spacer(minLength: 0)
        }
    }

    // MARK: Commands

    private func availableImages(_ theme: PresentationTheme) -> [MediaAsset] {
        var seen = Set<String>()
        return (theme.media + store.service.media).filter { !$0.isMovie && seen.insert($0.id).inserted }
    }

    private func availableVideos(_ theme: PresentationTheme) -> [MediaAsset] {
        var seen = Set<String>()
        return (theme.media + store.service.media).filter { $0.isMovie && seen.insert($0.id).inserted }
    }

    private func createLayout(in gallery: PresentationThemeGallery, from slide: StudioSlide? = nil) {
        var fields: JSONRecord = ["gallery_id": gallery.id, "name": store.unusedThemeName(slide?.label ?? "New layout")]
        fields["source_slide_id"] = slide?.id
        run("create_presentation_theme", fields)
    }

    private func edit(_ theme: PresentationTheme, _ element: SlideObject, _ fields: JSONRecord) {
        var args = fields
        args["theme_id"] = theme.id
        args["element_id"] = element.id
        run("edit_theme_element", args)
    }

    private func select(_ id: String, element: String? = nil) {
        CanvasTyping.releaseKeyboard()
        var args: JSONRecord = ["theme_id": id]
        args["element_id"] = element
        run("select_presentation_theme", args)
    }

    private func run(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// The surface behind the editor's list and inspector, matching the slide editor's inspector.
private struct EditorPane: ViewModifier {
    func body(content: Content) -> some View {
        let shape = Desk.rounded(min(Desk.panelRadius, 14))
        content
            .background(.white.opacity(0.045), in: shape)
            .overlay { shape.strokeBorder(Desk.edge.opacity(0.75), lineWidth: 1).allowsHitTesting(false) }
            .clipShape(shape)
    }
}
