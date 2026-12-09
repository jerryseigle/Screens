import SwiftUI

/// What a layout chosen in the Themes pop-up formats.
enum ThemeApplyScope: String, CaseIterable {
    case slide, presentation

    var title: String { self == .slide ? "This slide" : "All slides" }
}

/// A layout drawn on the slide it would format, without starting media playback.
struct ThemeLayoutArtwork: View {
    let store: StudioStore
    let theme: PresentationTheme

    var body: some View {
        let sample = store.selectedSlide
        Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                // A stage layout of another shape is drawn at its own size and fits inside the tile.
                SlideCanvas(slide: theme.previewSlide(using: sample), canvas: theme.canvasSize, media: sample.flatMap { store.media(for: $0) },
                            showTransparency: true)
                    .environment(\.slideObjectMedia, theme.media + store.service.media)
                    .environment(\.playsDeskMedia, false)
            }
            .allowsHitTesting(false)
    }
}

/// The pop-up beside Run, Edit, Bible and Media. It lists the galleries, then the layouts of the one opened.
/// Choosing a layout formats the selected slide or presentation. The pencil opens the theme editor.
struct ThemeBrowser: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var navigation = DeskNavigation.shared

    static let size = CGSize(width: 468, height: 560)

    private var gallery: PresentationThemeGallery? {
        store.presentationThemeGalleries.first { $0.id == navigation.themeBrowserGalleryID }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            DeskRule()
            ScrollView {
                Group {
                    if let gallery { layouts(in: gallery) } else { galleries }
                }
                .padding(.horizontal, 14).padding(.vertical, 14)
            }
            DeskRule()
            footer
        }
        .foregroundStyle(Desk.primary).tint(Desk.accent)
        .environment(\.slideObjectMedia, store.service.media)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("theme-browser")
    }

    private var header: some View {
        ZStack {
            Text(gallery?.name ?? "Themes").font(Desk.font(size: 14, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 76)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 2) {
                if let gallery {
                    Button { show("") } label: { Image(systemName: "chevron.backward") }
                        .buttonStyle(DeskIconButton(size: 30, tint: Desk.primary)).deskIcon("All themes")
                        .accessibilityIdentifier("theme-browser-back")
                    Spacer()
                    galleryMenu(gallery)
                    Button { edit(gallery) } label: { Image(systemName: "pencil") }
                        .buttonStyle(DeskIconButton(size: 30, tint: Desk.primary)).deskIcon("Edit " + gallery.name)
                        .accessibilityIdentifier("theme-browser-edit")
                } else {
                    mediaActionsToggle
                    Spacer()
                    Button(action: newGallery) { Image(systemName: "plus") }
                        .buttonStyle(DeskIconButton(size: 30, tint: Desk.primary)).deskIcon("New gallery")
                        .accessibilityIdentifier("theme-browser-new-gallery")
                }
            }
        }
        .padding(.horizontal, 10).frame(height: 46)
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
    }

    private var mediaActionsToggle: some View {
        let on = store.appliesThemeMediaActions
        return Button { run("set_theme_options", ["apply_media_actions": !on]) } label: { Image(systemName: on ? "photo.fill" : "photo") }
            .buttonStyle(DeskIconButton(size: 30, active: on))
            .deskIcon(on ? "Media actions are applied with layouts" : "Media actions are not applied with layouts")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("theme-browser-media-actions")
    }

    @ViewBuilder private var recents: some View {
        let recent = Array(store.recentPresentationThemes.prefix(3))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionCaption(label: "Recent")
                    Spacer()
                    Button("Clear") { run("set_theme_options", ["clear_recents": true]) }
                        .buttonStyle(.plain).font(Desk.font(size: 11, weight: .medium)).foregroundStyle(Desk.secondary)
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(recent) { theme in
                        Button { apply(theme) } label: {
                            tile(name: theme.name, detail: nil) { ThemeLayoutArtwork(store: store, theme: theme) }
                        }
                        .buttonStyle(DeskTileButton())
                        .disabled(navigation.themeBrowserTarget(navigation.themeBrowserScope, in: store) == nil)
                        .accessibilityLabel(theme.name)
                        .accessibilityIdentifier("theme-browser-recent-" + theme.id)
                    }
                }
                DeskRule().padding(.top, 4)
            }
            .padding(.bottom, 14)
        }
    }

    private var galleries: some View {
        VStack(alignment: .leading, spacing: 0) {
            recents
            galleryGrid
        }
    }

    private var galleryGrid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(store.presentationThemeGalleries) { gallery in
                let layouts = store.presentationThemes(in: gallery.id)
                Button { show(gallery.id) } label: {
                    tile(name: gallery.name, detail: layouts.count == 1 ? "1 layout" : "\(layouts.count) layouts") {
                        if let cover = layouts.first { ThemeLayoutArtwork(store: store, theme: cover) }
                        else {
                            Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                                .overlay { Image(systemName: "square.stack.3d.up").font(.title3).foregroundStyle(Desk.quiet) }
                        }
                    }
                }
                .buttonStyle(DeskTileButton())
                .accessibilityLabel(gallery.name)
                .accessibilityValue(layouts.count == 1 ? "1 layout" : "\(layouts.count) layouts")
                .accessibilityIdentifier("theme-browser-gallery-" + gallery.id)
                .contextMenu {
                    Button("Open") { show(gallery.id) }
                    Button("Edit Gallery…") { edit(gallery) }
                    Divider()
                    deleteGallery(gallery)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("theme-browser-galleries")
    }

    @ViewBuilder private func layouts(in gallery: PresentationThemeGallery) -> some View {
        let layouts = store.presentationThemes(in: gallery.id)
        if layouts.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up").font(Desk.font(size: 24, weight: .light)).foregroundStyle(Desk.secondary)
                Text("No layouts in this gallery").font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.secondary)
                Button("New Layout") { newLayout(in: gallery) }.buttonStyle(DeskControl(primary: true))
            }
            .frame(maxWidth: .infinity).padding(.top, 110)
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                ForEach(layouts) { theme in
                    Button { apply(theme) } label: {
                        tile(name: theme.name, detail: nil) { ThemeLayoutArtwork(store: store, theme: theme) }
                    }
                    .buttonStyle(DeskTileButton())
                    .disabled(navigation.themeBrowserTarget(navigation.themeBrowserScope, in: store) == nil)
                    .accessibilityLabel(theme.name)
                    .accessibilityIdentifier("theme-browser-layout-" + theme.id)
                    .contextMenu {
                        Button("Apply to This Slide") { apply(theme, to: .slide) }.disabled(navigation.themeBrowserTarget(.slide, in: store) == nil)
                        Button("Apply to All Slides") { apply(theme, to: .presentation) }.disabled(navigation.themeBrowserTarget(.presentation, in: store) == nil)
                        Divider()
                        Button("Edit Layout…") { edit(gallery, layout: theme) }
                        Button("Duplicate") {
                            run("create_presentation_theme", ["gallery_id": gallery.id, "copy_theme_id": theme.id,
                                                              "name": store.unusedThemeName(theme.name + " copy")])
                        }
                        Divider()
                        Button("Delete Layout…", role: .destructive) {
                            run("request_operator_removal", ["kind": "theme_layout", "target_id": theme.id])
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("theme-browser-layouts")
        }
    }

    private func tile<Artwork: View>(name: String, detail: String?, @ViewBuilder artwork: () -> Artwork) -> some View {
        VStack(spacing: 6) {
            artwork().deskPreviewFrame(radius: min(Desk.slideRadius, 7))
            VStack(spacing: 1) {
                Text(name).font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.primary)
                    .lineLimit(2).multilineTextAlignment(.center)
                if let detail { Text(detail).font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet) }
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Apply to").font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.secondary)
            HStack(spacing: 2) {
                ForEach(ThemeApplyScope.allCases, id: \.self) { scope in
                    DeskTab(title: scope.title, active: navigation.themeBrowserScope == scope,
                            identifier: "theme-browser-scope-" + scope.rawValue) {
                        run("show_theme_browser", ["visible": true, "scope": scope.rawValue])
                    }
                }
            }.deskTabTrack()
            Spacer(minLength: 6)
            Text(navigation.themeBrowserStatus(in: store)).font(Desk.font(size: 11)).lineLimit(1)
                .foregroundStyle(navigation.themeBrowserNotice(in: store) == nil ? Desk.quiet : Desk.next)
                .accessibilityIdentifier("theme-browser-status")
        }
        .padding(.horizontal, 14).frame(height: 46)
    }

    private func galleryMenu(_ gallery: PresentationThemeGallery) -> some View {
        Menu {
            Button("New Layout") { newLayout(in: gallery) }
            if let slide = store.selectedSlide {
                Button("New Layout from Selected Slide") { newLayout(in: gallery, from: slide) }
            }
            Button("Edit Gallery…") { edit(gallery) }
            Divider()
            deleteGallery(gallery)
        } label: {
            Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Desk.primary)
        .deskIcon("Options for " + gallery.name)
    }

    private func deleteGallery(_ gallery: PresentationThemeGallery) -> some View {
        Button("Delete Gallery…", role: .destructive) {
            run("request_operator_removal", ["kind": "theme_gallery", "target_id": gallery.id])
        }
        .disabled(gallery.id == PresentationThemeGallery.defaultID)
    }

    private func apply(_ theme: PresentationTheme, to scope: ThemeApplyScope? = nil) {
        var fields: JSONRecord = ["theme_id": theme.id]
        fields["scope"] = scope?.rawValue
        run("apply_theme_browser_layout", fields)
    }

    private func show(_ galleryID: String) {
        run("show_theme_browser", ["visible": true, "gallery_id": galleryID])
    }

    private func edit(_ gallery: PresentationThemeGallery, layout: PresentationTheme? = nil) {
        do {
            try store.perform("open_theme_gallery", ["gallery_id": gallery.id])
            if let layout { try store.perform("select_presentation_theme", ["theme_id": layout.id]) }
            try store.perform("open_workspace_view", ["view": "themes"])
        } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private func newGallery() {
        do {
            try store.perform("create_theme_gallery", ["name": store.unusedThemeGalleryName("New gallery")])
            try store.perform("open_workspace_view", ["view": "themes"])
        } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private func newLayout(in gallery: PresentationThemeGallery, from slide: StudioSlide? = nil) {
        var fields: JSONRecord = ["gallery_id": gallery.id, "name": store.unusedThemeName(slide?.label ?? "New layout")]
        fields["source_slide_id"] = slide?.id
        do {
            try store.perform("create_presentation_theme", fields)
            try store.perform("open_workspace_view", ["view": "themes"])
        } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private func run(_ name: String, _ fields: JSONRecord) {
        do { try store.perform(name, fields) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
