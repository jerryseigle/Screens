import SwiftUI

/// Used by both the slide menus and the per-content choices in Looks.
struct ThemeGalleryMenus<LayoutChoice: View>: View {
    let store: StudioStore
    @ViewBuilder let layoutChoice: (PresentationTheme) -> LayoutChoice

    var body: some View {
        ForEach(store.presentationThemeGalleries) { gallery in
            let layouts = store.presentationThemes(in: gallery.id)
            Menu {
                ForEach(layouts, content: layoutChoice)
            } label: {
                Label(gallery.name, systemImage: "folder")
            }
            .disabled(layouts.isEmpty)
        }
    }
}

/// Each layout is pictured on the slide it would format.
struct ApplyThemeMenu: View {
    @ObservedObject var store: StudioStore
    let target: [String: String]
    let run: DeskRun

    /// The slide used for the pictures: the slide itself, or the first slide of a presentation.
    private var sample: StudioSlide? {
        if let id = target["slide_id"] {
            return store.service.items.lazy.flatMap(\.slides).first { $0.id == id }
        }
        return store.service.items.first { $0.id == target["item_id"] }?.slides.first
    }

    var body: some View {
        let sample = self.sample
        Menu("Themes") {
            Section(target["slide_id"] == nil ? "Apply to Every Slide" : "Apply to This Slide") {
                ThemeGalleryMenus(store: store) { theme in
                    Button {
                        var fields = target
                        fields["theme_id"] = theme.id
                        run("apply_presentation_theme", fields)
                    } label: {
                        Label {
                            Text(theme.name)
                        } icon: {
                            if let picture = ThemeMenuArtwork.picture(of: theme, on: sample, in: store) { picture }
                            else { Image(systemName: "rectangle.dashed") }
                        }
                        // Mac menus leave out a label's picture unless asked for both.
                        .labelStyle(.titleAndIcon)
                    }
                }
            }
            Divider()
            Menu("Edit Layout") {
                ThemeGalleryMenus(store: store) { theme in
                    Button(theme.name) { edit(theme.id) }
                }
            }.disabled(store.presentationThemes.isEmpty)
            if let slideID = target["slide_id"] {
                Menu("New Layout from This Slide") {
                    destinations(name: sample?.label ?? "New layout", sourceSlideID: slideID)
                }
            }
            Menu("New Layout") { destinations(name: "New layout") }
        }
    }

    private func destinations(name: String, sourceSlideID: String? = nil) -> some View {
        ForEach(store.presentationThemeGalleries) { gallery in
            Button(gallery.name) {
                var fields: JSONRecord = ["name": store.unusedThemeName(name), "gallery_id": gallery.id]
                fields["source_slide_id"] = sourceSlideID
                create(fields)
            }
        }
    }

    private func edit(_ themeID: String) {
        run("open_workspace_view", ["view": "themes"])
        run("select_presentation_theme", ["theme_id": themeID])
    }

    private func create(_ fields: JSONRecord) {
        do {
            try store.perform("open_workspace_view", ["view": "themes"])
            try store.perform("create_presentation_theme", fields)
        } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}

/// Menus accept pictures, not live views, so each theme is drawn once and kept until it or the slide changes.
@MainActor
enum ThemeMenuArtwork {
    private struct Entry {
        let theme: PresentationTheme
        let slide: StudioSlide?
        let mediaID: String?
        let picture: Image
    }
    private static var entries: [String: Entry] = [:]

    static func picture(of theme: PresentationTheme, on slide: StudioSlide?, in store: StudioStore) -> Image? {
        let media = slide.flatMap { store.media(for: $0) }
        let key = theme.id + "|" + (slide?.id ?? "")
        if let known = entries[key], known.theme == theme, known.slide == slide, known.mediaID == media?.id {
            return known.picture
        }
        let size = CGSize(width: 112, height: 63)
        let canvas = SlideCanvas(slide: theme.previewSlide(using: slide), media: media, showTransparency: true)
            .environment(\.slideObjectMedia, theme.media + store.service.media)
            // Draw photos and movie posters immediately instead of loading them after the menu is open.
            .environment(\.capturesDeskMedia, true)
            .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        #if os(macOS)
        guard let drawn = renderer.nsImage else { return nil }
        drawn.size = size
        let picture = Image(nsImage: drawn)
        #else
        guard let drawn = renderer.uiImage else { return nil }
        let picture = Image(uiImage: drawn)
        #endif
        if entries.count > 240 { entries.removeAll() }
        entries[key] = Entry(theme: theme, slide: slide, mediaID: media?.id, picture: picture)
        return picture
    }
}

extension StudioStore {
    /// A theme name that is not in the library yet, numbered when the suggestion is taken.
    func unusedThemeName(_ base: String) -> String {
        unusedLibraryName(base, existing: presentationThemes.map(\.name))
    }
}

private func unusedLibraryName(_ base: String, existing: [String]) -> String {
    var candidate = base
    var number = 2
    while existing.contains(where: { $0.localizedCaseInsensitiveCompare(candidate) == .orderedSame }) {
        candidate = base + " " + String(number)
        number += 1
    }
    return candidate
}

/// The gallery cover uses the first layout as it would appear in the workspace that opened the gallery.
struct ThemeGalleryCard<Preview: View>: View {
    let name: String
    let count: Int
    @ViewBuilder let preview: () -> Preview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay {
                    if count > 0 { preview() }
                    else {
                        Image(systemName: "folder").foregroundStyle(Desk.quiet)
                            .font(.title2)
                    }
                }
                .deskPreviewFrame(radius: min(Desk.slideRadius, 7))
                .allowsHitTesting(false)
            HStack(spacing: 7) {
                Image(systemName: "folder").foregroundStyle(Desk.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(Desk.font(size: 13, weight: .semibold))
                        .foregroundStyle(Desk.primary).lineLimit(2)
                    Text(count == 1 ? "1 layout" : "\(count) layouts")
                        .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Desk.quiet)
            }
        }
        .deskCard(padding: 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(count == 1 ? "1 layout" : "\(count) layouts")
    }
}

struct PresentationThemeDesk: View {
    @ObservedObject var store: StudioStore
    let done: () -> Void

    private var openGallery: PresentationThemeGallery? {
        store.presentationThemeGalleries.first { $0.id == store.selectedThemeGalleryID }
    }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Themes", symbol: "paintbrush", done: done) {
                if let gallery = openGallery {
                    layoutActions(in: gallery)
                } else {
                    Button {
                        let names = store.presentationThemeGalleries.map(\.name)
                        run("create_theme_gallery", ["name": unusedLibraryName("New gallery", existing: names)])
                    } label: { Label("New gallery", systemImage: "folder.badge.plus") }
                        .buttonStyle(DeskControl(floating: true))
                }
            }
            DeskPageColumn(maxWidth: 940) {
                if let gallery = openGallery {
                    galleryContents(gallery)
                } else {
                    galleryIndex
                }
            }.id(openGallery?.id)
        }
    }

    private var galleryIndex: some View {
        DeskSection(title: "Galleries") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 264), spacing: 12, alignment: .top)],
                      alignment: .leading, spacing: 12) {
                ForEach(store.presentationThemeGalleries) { gallery in
                    let layouts = store.presentationThemes(in: gallery.id)
                    Button {
                        run("open_theme_gallery", ["gallery_id": gallery.id])
                    } label: {
                        ThemeGalleryCard(name: gallery.name, count: layouts.count) {
                            if let first = layouts.first { artwork(first) }
                        }
                    }
                    .buttonStyle(DeskTileButton())
                    .accessibilityIdentifier("theme-gallery-" + gallery.id)
                }
            }
            .accessibilityIdentifier("theme-galleries")
        }
    }

    @ViewBuilder private func galleryContents(_ gallery: PresentationThemeGallery) -> some View {
        let layouts = store.presentationThemes(in: gallery.id)
        HStack {
            Button { run("open_theme_gallery", [:]) } label: {
                Label("All galleries", systemImage: "chevron.backward")
            }.buttonStyle(DeskControl())
            Spacer()
            galleryActions(gallery, isEmpty: layouts.isEmpty)
        }
        EditorWritingField(name: "Gallery name", value: gallery.name) {
            run("rename_theme_gallery", ["gallery_id": gallery.id, "name": $0])
        }.frame(maxWidth: 360, alignment: .leading)
        if layouts.isEmpty {
            DeskEmpty(icon: "square.stack.3d.up", title: "No layouts in this gallery",
                      action: "New layout", tapped: { createLayout(in: gallery) })
        } else {
            layoutStrip(layouts)
            if let theme = store.selectedPresentationTheme, theme.resolvedGalleryID == gallery.id {
                content(theme).id(theme.id)
            }
        }
    }

    private func galleryActions(_ gallery: PresentationThemeGallery, isEmpty: Bool) -> some View {
        Menu {
            if let index = store.presentationThemeGalleries.firstIndex(where: { $0.id == gallery.id }) {
                Button("Move gallery earlier") { run("move_theme_gallery", ["gallery_id": gallery.id, "index": index - 1]) }
                    .disabled(index == 0)
                Button("Move gallery later") { run("move_theme_gallery", ["gallery_id": gallery.id, "index": index + 1]) }
                    .disabled(index + 1 == store.presentationThemeGalleries.count)
            }
            if gallery.id != PresentationThemeGallery.defaultID,
               let destination = store.presentationThemeGalleries.first(where: { $0.id == PresentationThemeGallery.defaultID }) {
                Divider()
                if isEmpty {
                    Button("Delete empty gallery", role: .destructive) { run("delete_theme_gallery", ["gallery_id": gallery.id]) }
                } else {
                    Menu("Delete gallery…") {
                        Button("Move layouts to \(destination.name) and delete gallery", role: .destructive) {
                            run("delete_theme_gallery", ["gallery_id": gallery.id])
                        }
                    }
                }
            }
        } label: { DeskMenuLabel(title: "Gallery options", symbol: "folder") }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func artwork(_ theme: PresentationTheme) -> some View {
        SlideCanvas(slide: theme.previewSlide(using: store.selectedSlide),
                    media: store.selectedSlide.flatMap { store.media(for: $0) }, showTransparency: true)
            .environment(\.slideObjectMedia, theme.media + store.service.media)
            .environment(\.playsDeskMedia, false)
            .allowsHitTesting(false)
    }

    private func createLayout(in gallery: PresentationThemeGallery, from slide: StudioSlide? = nil) {
        var fields: JSONRecord = ["gallery_id": gallery.id, "name": store.unusedThemeName(slide?.label ?? "New layout")]
        fields["source_slide_id"] = slide?.id
        run("create_presentation_theme", fields)
    }

    private func layoutActions(in gallery: PresentationThemeGallery) -> some View {
        Menu {
            Button("New layout") { createLayout(in: gallery) }
            if let slide = store.selectedSlide {
                Button("Create from selected slide") { createLayout(in: gallery, from: slide) }
            }
            if let theme = store.selectedPresentationTheme, theme.resolvedGalleryID == gallery.id {
                Button("Duplicate layout") {
                    run("create_presentation_theme", ["gallery_id": gallery.id, "name": store.unusedThemeName(theme.name + " copy"), "copy_theme_id": theme.id])
                }
                Menu("Move layout to gallery") {
                    ForEach(store.presentationThemeGalleries.filter { $0.id != gallery.id }) { destination in
                        Button(destination.name) {
                            run("move_presentation_theme", ["theme_id": theme.id, "gallery_id": destination.id])
                        }
                    }
                }.disabled(store.presentationThemeGalleries.count < 2)
                Divider()
                Button("Delete layout", role: .destructive) { run("delete_presentation_theme", ["theme_id": theme.id]) }
            }
        } label: { DeskMenuLabel(title: "Manage layouts", symbol: "square.stack.3d.up") }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func layoutStrip(_ layouts: [PresentationTheme]) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(layouts) { theme in
                    let chosen = theme.id == store.selectedPresentationTheme?.id
                    Button { select(theme.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                                .overlay { artwork(theme) }
                                .deskPreviewFrame(ring: chosen ? Desk.accent : nil, emphasized: chosen, radius: min(Desk.slideRadius, 7))
                            Text(theme.name).font(Desk.font(size: 11.5, weight: chosen ? .semibold : .medium))
                                .foregroundStyle(chosen ? Desk.primary : Desk.secondary).lineLimit(1)
                        }
                        .frame(width: 152)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DeskTileButton())
                    .accessibilityLabel(theme.name)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }.padding(.horizontal, 3).padding(.vertical, 6)
        }
        .accessibilityIdentifier("theme-library")
    }

    @ViewBuilder private func content(_ theme: PresentationTheme) -> some View {
        EditorWritingField(name: "Layout name", value: theme.name) { name in
            run("update_presentation_theme", ["theme_id": theme.id, "name": name])
        }.frame(maxWidth: 360, alignment: .leading)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Theme canvas", selection: Binding(get: { store.themeEditorPreview }, set: {
                    run("set_theme_editor_mode", ["mode": $0 ? "preview" : "layout"])
                })) {
                    Text("Layout").tag(false)
                    Text("Preview").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 190)
                if store.themeEditorPreview, let slide = store.selectedSlide {
                    Text(slide.label).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
                }
                Spacer()
            }
            Group {
                if store.themeEditorPreview {
                    SlideCanvas(slide: theme.previewSlide(using: store.selectedSlide),
                                media: store.selectedSlide.flatMap { store.media(for: $0) }, showTransparency: true)
                        .background(.black).deskPreviewFrame(radius: min(Desk.slideRadius, 6))
                        .padding(.vertical, 18)
                } else {
                    artboard(theme).aspectRatio(16.0 / 9, contentMode: .fit)
                }
            }.environment(\.slideObjectMedia, theme.media + store.service.media)
                .frame(maxHeight: 340)
                .frame(maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { applyActions(theme) }
                VStack(alignment: .leading, spacing: 8) { applyActions(theme) }
            }
        }
        .deskCard(padding: 14)
        HStack {
            Text("Theme objects").font(Desk.font(size: 13, weight: .semibold))
            Spacer()
            addElement(theme)
        }
        if !theme.elements.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(theme.elements) { element in
                        Button { select(theme.id, element: element.id) } label: {
                            Label(element.editorName(media: theme.media), systemImage: element.editorSymbol)
                        }
                        .buttonStyle(DeskControl(primary: element.id == store.selectedThemeElement?.id))
                    }
                }
            }
        }
        if let element = store.selectedThemeElement {
            VStack(alignment: .leading, spacing: 12) {
                EditorObjectFormat(store: store, object: element, media: availableImages(theme),
                                   run: run, editingTheme: true) { fields in
                    edit(theme, element, fields)
                }.id(element.id)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { objectActions(theme, element) }
                    VStack(alignment: .leading, spacing: 8) { objectActions(theme, element) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .deskCard(padding: 14)
        }
    }

    private func artboard(_ theme: PresentationTheme) -> some View {
        let layout = StudioSlide(id: theme.id, label: theme.name, theme: .ink, objects: theme.elements, triggersTheme: false)
        return StudioArtboard(slide: layout, media: nil, selection: Binding(get: { store.selectedThemeElement?.id }, set: {
            if let id = $0 { select(theme.id, element: id) }
        }), animationPreview: nil, edit: {}, update: { id, fields in
            if let element = theme.elements.first(where: { $0.id == id }) { edit(theme, element, fields) }
        }, move: { id, dx, dy in
            if let element = theme.elements.first(where: { $0.id == id }) {
                edit(theme, element, ["x": min(1, max(0, element.x + dx)), "y": min(1, max(0, element.y + dy))])
            }
        })
    }

    @ViewBuilder private func applyActions(_ theme: PresentationTheme) -> some View {
        Button("Apply to selected slide") {
            if let slide = store.selectedSlide {
                run("apply_presentation_theme", ["theme_id": theme.id, "slide_id": slide.id])
            }
        }.buttonStyle(DeskControl()).disabled(store.selectedSlide == nil)
        Button("Apply to presentation") {
            if let item = store.selectedItem {
                run("apply_presentation_theme", ["theme_id": theme.id, "item_id": item.id])
            }
        }.buttonStyle(DeskControl()).disabled(store.selectedItem?.slides.isEmpty != false)
    }

    private func addElement(_ theme: PresentationTheme) -> some View {
        Menu {
            ForEach([SlideElementKind.text, .rectangle, .ellipse], id: \.self) { kind in
                Button(kind == .text ? "Text slot" : kind.rawValue.capitalized) {
                    run("add_theme_element", ["theme_id": theme.id, "kind": kind.rawValue])
                }
            }
            Menu("Image") {
                ForEach(availableImages(theme)) { image in
                    Button(image.name) { run("add_theme_element", ["theme_id": theme.id, "kind": "image", "media_id": image.id]) }
                }
            }.disabled(availableImages(theme).isEmpty)
        } label: { Label("Add object", systemImage: "plus") }.menuStyle(.borderlessButton).fixedSize()
    }

    @ViewBuilder private func objectActions(_ theme: PresentationTheme, _ element: SlideObject) -> some View {
        Stepper("Depth " + String(element.z), value: Binding(get: { element.z }, set: { edit(theme, element, ["z": $0]) }),
                in: -10_000...10_000).fixedSize()
        Toggle("Visible", isOn: Binding(get: { element.hidden != true }, set: { edit(theme, element, ["hidden": !$0]) }))
            .fixedSize()
        Spacer(minLength: 0)
        Button("Remove object", role: .destructive) {
            run("remove_theme_element", ["theme_id": theme.id, "element_id": element.id])
        }.buttonStyle(DeskControl())
    }

    private func availableImages(_ theme: PresentationTheme) -> [MediaAsset] {
        var seen = Set<String>()
        return (theme.media + store.service.media).filter { !$0.isMovie && seen.insert($0.id).inserted }
    }

    private func edit(_ theme: PresentationTheme, _ element: SlideObject, _ fields: JSONRecord) {
        var args = fields
        args["theme_id"] = theme.id
        args["element_id"] = element.id
        run("edit_theme_element", args)
    }

    private func select(_ id: String, element: String? = nil) {
        var args: JSONRecord = ["theme_id": id]
        args["element_id"] = element
        run("select_presentation_theme", args)
    }

    private func run(_ name: String, _ args: JSONRecord) {
        do { try store.perform(name, args) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
