import SwiftUI

struct ApplyThemeMenu: View {
    @ObservedObject var store: StudioStore
    let target: [String: String]
    let run: DeskRun

    var body: some View {
        Menu("Apply theme") {
            ForEach(store.presentationThemes) { theme in
                Button(theme.name) {
                    var fields = target
                    fields["theme_id"] = theme.id
                    run("apply_presentation_theme", fields)
                }
            }
            Divider()
            Button("Edit themes…") { run("open_workspace_view", ["view": "themes"]) }
        }
    }
}

struct PresentationThemeDesk: View {
    @ObservedObject var store: StudioStore
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Themes", symbol: "paintbrush", detail: "Reusable slide designs", done: done) {
                libraryActions
            }
            DeskPageColumn(maxWidth: 940) {
                if !store.presentationThemes.isEmpty { gallery }
                if let theme = store.selectedPresentationTheme {
                    content(theme).id(theme.id)
                }
            }
        }
    }

    /// Each theme is shown on the selected slide so designs can be compared before choosing one to edit.
    private var gallery: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(store.presentationThemes) { theme in
                    let chosen = theme.id == store.selectedPresentationTheme?.id
                    Button { select(theme.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                                .overlay {
                                    SlideCanvas(slide: theme.previewSlide(using: store.selectedSlide),
                                                media: store.selectedSlide.flatMap { store.media(for: $0) }, showTransparency: true)
                                        .environment(\.slideObjectMedia, theme.media + store.service.media)
                                        .allowsHitTesting(false)
                                }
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
        .scrollIndicators(.hidden)
        .environment(\.playsDeskMedia, false)
        .accessibilityIdentifier("theme-library")
    }

    private var libraryActions: some View {
        Menu {
            Button("New theme") { run("create_presentation_theme", ["name": uniqueName("New theme")]) }
            if let slide = store.selectedSlide {
                Button("Create from selected slide") {
                    run("create_presentation_theme", ["name": uniqueName(slide.label), "source_slide_id": slide.id])
                }
            }
            if let theme = store.selectedPresentationTheme {
                Button("Duplicate theme") { run("create_presentation_theme", ["name": uniqueName(theme.name + " copy"), "copy_theme_id": theme.id]) }
                Divider()
                Button("Delete theme", role: .destructive) { run("delete_presentation_theme", ["theme_id": theme.id]) }
            }
        } label: { Label("Manage themes", systemImage: "square.stack.3d.up").font(Desk.font(size: 12, weight: .semibold)) }
        .deskGlassMenu().controlSize(.regular).fixedSize()
    }

    private func uniqueName(_ base: String) -> String {
        let existing = Set(store.presentationThemes.map(\.name))
        var candidate = base
        var number = 2
        while existing.contains(candidate) { candidate = base + " " + String(number); number += 1 }
        return candidate
    }

    @ViewBuilder private func content(_ theme: PresentationTheme) -> some View {
        EditorWritingField(name: "Theme name", value: theme.name) { name in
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
        } label: { Label("Add object", systemImage: "plus") }.menuStyle(.button).buttonStyle(.bordered).buttonBorderShape(.capsule).fixedSize()
    }

    @ViewBuilder private func objectActions(_ theme: PresentationTheme, _ element: SlideObject) -> some View {
        Stepper("Depth " + String(element.z), value: Binding(get: { element.z }, set: { edit(theme, element, ["z": $0]) }),
                in: -10_000...10_000).fixedSize()
        Toggle("Visible", isOn: Binding(get: { element.hidden != true }, set: { edit(theme, element, ["hidden": !$0]) }))
            .fixedSize()
        Spacer(minLength: 0)
        Button("Remove object", role: .destructive) {
            run("remove_theme_element", ["theme_id": theme.id, "element_id": element.id])
        }.buttonStyle(.bordered).buttonBorderShape(.capsule)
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
