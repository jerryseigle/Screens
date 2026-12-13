import SwiftUI

@MainActor
final class DisplayThemeChooserState: ObservableObject {
    struct Selection {
        let outputID: String
        var themeID: String?
        var galleryID: String?

        @MainActor func canApply(in store: StudioStore) -> Bool {
            guard let themeID else { return true }
            return store.presentationThemes.contains { $0.id == themeID }
        }

        func notice(for output: StudioOutput, kind: ItemKind?) -> String? {
            if !output.displayLook.visibleLayers.contains(.slide) { return "The Slide layer is hidden on this display." }
            if let kind, output.displayLook.themeOverrides[kind.rawValue] != nil { return "This content uses its own setting under Themes by content." }
            return nil
        }
    }

    @Published private(set) var selection: Selection?

    func dismiss() { selection = nil }

    func register(in store: StudioStore, navigation: DeskNavigation) {
        let output = PresentationCommands.outputID
        let candidate = CommandField("theme_id", "string", "Theme from list_presentation_themes. Omit for the original slide design.", required: false)
        let gallery = CommandField("gallery_id", "string", "Gallery from list_theme_galleries. Omit for the gallery overview.", required: false)
        let result = CommandField.structure([
            CommandField("open", "boolean", "Whether a display theme chooser is open."),
            CommandField("output_id", "string", "Display being configured.", required: false), candidate, gallery,
            CommandField("slide_id", "string", "Selected slide used in the comparison.", required: false),
            CommandField("can_apply", "boolean", "Whether Use theme is enabled for the current choice.", required: false),
            CommandField("notice", "string", "Visible notice about the selected display’s Slide layer or content-specific theme.", required: false)
        ])
        let state = { [self, weak store] () -> JSONRecord in
            guard let selection, let store, let display = store.ownOutputs.first(where: { $0.id == selection.outputID }) else {
                return ["open": false]
            }
            var record: JSONRecord = ["open": true, "output_id": selection.outputID]
            record["theme_id"] = selection.themeID
            record["gallery_id"] = store.presentationThemeGalleries.first { $0.id == selection.galleryID }?.id
            record["slide_id"] = store.selectedSlide?.id
            record["can_apply"] = selection.canApply(in: store)
            record["notice"] = selection.notice(for: display, kind: store.selectedItem?.kind)
            return record
        }
        func current(_ args: JSONRecord) throws -> Selection {
            guard let selection, selection.outputID == args["output_id"] as? String else {
                throw StudioError("Open the theme chooser for that display first.")
            }
            return selection
        }
        store.registerNativeTool(name: "get_display_theme_chooser", description: "Read the display, open gallery and candidate layout in the visual chooser. Use preview_presentation_theme to inspect a candidate on the selected slide.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "open_display_theme_chooser", description: "Browse galleries and the original slide design for one display. The preview starts with its current default layout.",
                                 inputs: CommandField.structure([output]), outputSchema: result) { [self, weak store, weak navigation] args in
            guard let display = store?.ownOutputs.first(where: { $0.id == args["output_id"] as? String }), let navigation else {
                throw StudioError("Choose an existing display.")
            }
            if navigation.destination != .looks || navigation.form != nil || (navigation.lookOutputID != nil && navigation.lookOutputID != display.id) {
                navigation.open(.looks, lookOutputID: display.id)
            }
            selection = Selection(outputID: display.id, themeID: display.displayLook.themeID)
            return state()
        }
        store.registerNativeTool(name: "browse_display_theme_gallery", description: "Open a gallery of layouts in the display chooser or return to the gallery overview. Keeps the current preview and display assignment.",
                                 inputs: CommandField.structure([output, gallery]), outputSchema: result) { [self, weak store] args in
            var next = try current(args)
            let id = args["gallery_id"] as? String
            if let id, store?.presentationThemeGalleries.contains(where: { $0.id == id }) != true {
                throw StudioError("Choose an available theme gallery.")
            }
            next.galleryID = id
            selection = next
            return state()
        }
        store.registerNativeTool(name: "preview_display_theme_choice", description: "Highlight a default theme or the original design in the open chooser. Live content and display settings stay as they are.",
                                 inputs: CommandField.structure([output, candidate]), outputSchema: result) { [self, weak store] args in
            var next = try current(args)
            let id = args["theme_id"] as? String
            if let id {
                guard let theme = store?.presentationThemes.first(where: { $0.id == id }) else {
                    throw StudioError("Choose an available theme layout.")
                }
                next.galleryID = theme.resolvedGalleryID
            } else {
                next.galleryID = nil
            }
            next.themeID = id
            selection = next
            return state()
        }
        store.registerNativeTool(name: "apply_display_theme_choice", description: "Use the highlighted choice as this display’s default theme. Content-specific overrides are kept. Closes the chooser.",
                                 inputs: CommandField.structure([output]), outputSchema: result) { [self, weak store] args in
            let choice = try current(args)
            guard let store else { throw StudioError("Open Screens first.") }
            var settings: JSONRecord = ["output_id": choice.outputID]
            if let id = choice.themeID { settings["theme_id"] = id } else { settings["use_slide_design"] = true }
            try store.perform("set_output_look", settings)
            dismiss()
            return state()
        }
        store.registerNativeTool(name: "close_display_theme_chooser", description: "Close the visual chooser and discard the highlighted choice.",
                                 inputs: CommandField.structure([output]), outputSchema: result) { [self] args in
            _ = try current(args)
            dismiss()
            return state()
        }
    }
}

struct DisplayThemeChooser: View {
    let store: StudioStore
    let output: StudioOutput
    let selection: DisplayThemeChooserState.Selection
    let run: DeskRun

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a default theme").font(Desk.font(size: 13, weight: .semibold))
            if let slide = store.selectedSlide {
                Text([store.selectedItem?.title, slide.label].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Desk.secondary)
            }
            if let gallery = store.presentationThemeGalleries.first(where: { $0.id == selection.galleryID }) {
                HStack(spacing: 6) {
                    Button { browse(nil) } label: {
                        Label("Galleries", systemImage: "chevron.backward")
                    }
                    .buttonStyle(DeskControl())
                    Text(gallery.name).font(Desk.font(size: 12, weight: .semibold)).lineLimit(2)
                }
                let layouts = store.presentationThemes(in: gallery.id)
                if layouts.isEmpty {
                    Text("No layouts in this gallery.").font(.caption).foregroundStyle(Desk.secondary)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
                        ForEach(layouts) { theme in tile(theme: theme) }
                    }
                }
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 9) {
                    tile(theme: nil)
                    ForEach(store.presentationThemeGalleries) { gallery in
                        let layouts = store.presentationThemes(in: gallery.id)
                        Button { browse(gallery.id) } label: {
                            ThemeGalleryCard(name: gallery.name, count: layouts.count) {
                                if let first = layouts.first {
                                    DisplayThemeArtwork(store: store, output: output, theme: first)
                                }
                            }
                        }
                        .buttonStyle(DeskTileButton())
                        .accessibilityLabel("Open " + gallery.name + " gallery")
                    }
                }
            }
            if let notice = selection.notice(for: output, kind: store.selectedItem?.kind) {
                Text(notice).font(.caption).foregroundStyle(Desk.secondary)
            }
            HStack {
                if let candidate = store.presentationThemes.first(where: { $0.id == selection.themeID }),
                   candidate.resolvedGalleryID != selection.galleryID {
                    Text(candidate.name).font(.caption).foregroundStyle(Desk.secondary).lineLimit(2)
                        .accessibilityLabel("Previewing " + candidate.name)
                }
                Spacer(minLength: 0)
                Button("Cancel") { run("close_display_theme_chooser", ["output_id": output.id]) }
                    .buttonStyle(DeskControl())
                Button("Use theme") { run("apply_display_theme_choice", ["output_id": output.id]) }
                    .buttonStyle(DeskControl(primary: true))
                    .disabled(!selection.canApply(in: store))
            }
        }
        .deskCard(padding: 12)
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 98, maximum: 230), spacing: 8)]
    }

    private func browse(_ galleryID: String?) {
        var args: JSONRecord = ["output_id": output.id]
        args["gallery_id"] = galleryID
        run("browse_display_theme_gallery", args)
    }

    private func tile(theme: PresentationTheme?) -> some View {
        let name = theme?.name ?? "Use slide design"
        let chosen = selection.themeID == theme?.id
        let assigned = output.displayLook.themeID == theme?.id
        return Button {
            var args: JSONRecord = ["output_id": output.id]
            args["theme_id"] = theme?.id
            run("preview_display_theme_choice", args)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                DisplayThemeArtwork(store: store, output: output, theme: theme)
                    .deskPreviewFrame(ring: chosen ? Desk.accent : nil, emphasized: chosen, radius: min(Desk.slideRadius, 7))
                HStack(spacing: 4) {
                    Text(name).font(Desk.font(size: 11, weight: chosen ? .semibold : .regular)).lineLimit(2)
                    if assigned {
                        Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Desk.next)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DeskTileButton())
        .accessibilityLabel(name + (assigned ? ", current default" : ""))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Both the comparison tiles and the enlarged preview render the same draft slide without starting media playback.
struct DisplayThemeArtwork: View {
    let store: StudioStore
    let output: StudioOutput
    let theme: PresentationTheme?

    var body: some View {
        let source = store.selectedSlide ?? StudioSlide(id: "chooser-sample", label: "Sample slide", theme: .ink,
                                                        objects: [SlideObject(id: "chooser-text", text: "Sample lyrics")], triggersTheme: false)
        let slide = theme?.applying(to: source) ?? source
        let showsMedia = output.displayLook.visibleLayers.contains(.media)
        Color.black.aspectRatio(16.0 / 9, contentMode: .fit).overlay {
            if showsMedia, !source.hasAssignedMedia, let prior = output.visibleMedia {
                SlideCanvas(slide: prior.slide, media: prior.backgroundMedia, backgroundOnly: true)
            }
            SlideCanvas(slide: slide, media: store.media(for: source), hideBackdrop: !showsMedia)
                .environment(\.slideObjectMedia, (theme?.media ?? []) + store.service.media)
        }
        .environment(\.playsDeskMedia, false)
    }
}
