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

    func unusedThemeGalleryName(_ base: String) -> String {
        unusedLibraryName(base, existing: presentationThemeGalleries.map(\.name))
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
