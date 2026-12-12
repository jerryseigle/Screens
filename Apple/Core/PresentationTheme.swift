import Foundation

/// A theme's text boxes are slots for the source words. Other objects are reusable artwork.
struct PresentationTheme: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var elements: [SlideObject]
    var media: [MediaAsset] = []
    // Layouts saved before galleries were introduced belong to General and keep their original IDs.
    var galleryID: String?
    var resolvedGalleryID: String { galleryID ?? PresentationThemeGallery.defaultID }
    /// Drawn on every slide the layout formats, above Media and behind the slide's objects.
    var backgroundColor: String?
    var backgroundOpacity: Double?
    /// The Media a formatted slide starts: an asset in `media`, or a built-in design written as theme:<name>.
    var mediaAction: String?
    /// Guide lines placed in the theme editor.
    var guides: [PlacedGuide]?
    /// The size a stage layout is laid out at, for a stage screen that is not 16:9. Slide themes are always 1920 × 1080.
    var canvas: CanvasSize?

    var canvasSize: CanvasSize { canvas ?? .standard }

    var mediaActionDesign: SlideTheme? {
        guard let action = mediaAction, action.hasPrefix("theme:") else { return nil }
        return SlideTheme(rawValue: String(action.dropFirst(6)))
    }
    var mediaActionAssetID: String? { mediaAction.flatMap { $0.hasPrefix("theme:") ? nil : $0 } }

    var editorSlide: StudioSlide {
        var slide = StudioSlide(id: id, label: name, theme: .ink, objects: elements, triggersTheme: false)
        slide.backgroundColor = backgroundColor
        slide.backgroundOpacity = backgroundOpacity
        return slide
    }

    static let starters: [PresentationTheme] = [
        PresentationTheme(id: "theme-centered", name: "Centered lyrics", elements: [
            SlideObject(id: "centered-lyrics", text: "Lyrics", fontSize: 84, width: 0.87, weight: .semibold)
        ]),
        PresentationTheme(id: "theme-lower-third", name: "Lower third", elements: [
            SlideObject(id: "lower-third-band", text: "", x: 0.5, y: 0.82, z: -1, color: "#10151B",
                        kind: .rectangle, width: 1, height: 0.24, opacity: 0.84),
            SlideObject(id: "lower-third-lyrics", text: "Lyrics", x: 0.5, y: 0.82, fontSize: 59,
                        width: 0.87, height: 0.22, alignment: .left, weight: .semibold)
        ])
    ]

    static func capturing(_ slide: StudioSlide, name: String, assets: [MediaAsset]) -> Self {
        var textIndex = 0
        let elements = slide.objects.map { source in
            var element = source
            element.groupID = nil
            element.themeDecoration = nil
            if element.elementKind == .text {
                textIndex += 1
                element.text = "Text " + String(textIndex)
            }
            return element
        }
        var theme = Self(name: name, elements: elements)
        theme.collectImages(from: assets)
        return theme
    }

    mutating func collectImages(from assets: [MediaAsset]) {
        let needed = Set(elements.flatMap(\.referencedMediaIDs) + [mediaActionAssetID].compactMap { $0 })
        var collected = Set<String>()
        media = (media + assets).filter { needed.contains($0.id) && collected.insert($0.id).inserted }
    }

    func validate() throws {
        try StudioValidation.name(id, "Theme ID")
        try StudioValidation.name(name, "Theme name")
        try PlacedGuide.validate(guides ?? [], canvas: canvasSize)
        if let canvas, canvas.clamped() != canvas { throw StudioError("Give a layout size in whole pixels from 320 to 7680.") }
        var ids = Set<String>()
        let imageIDs = Set(media.map(\.id))
        let actionID = mediaActionAssetID
        guard imageIDs.count == media.count,
              imageIDs == Set(elements.flatMap(\.referencedMediaIDs) + [actionID].compactMap { $0 }),
              media.allSatisfy({ asset in
                  !asset.isMovie || asset.id == actionID
                      || elements.contains { ($0.elementKind == .video && $0.mediaID == asset.id) || $0.style?.text("fill_media_id") == asset.id }
              }) else {
            throw StudioError("Theme artwork must use images or videos from the media library.")
        }
        if mediaAction != nil, mediaActionDesign == nil, actionID == nil || !imageIDs.contains(actionID!) {
            throw StudioError("Choose a built-in design or a library item for the layout's media action.")
        }
        try StudioValidation.background(color: backgroundColor, opacity: backgroundOpacity)
        for element in elements {
            try StudioValidation.name(element.id, "Theme object ID")
            guard ids.insert(element.id).inserted else { throw StudioError("Theme object IDs must be unique.") }
            try StudioValidation.object(element)
            if element.elementKind.showsMedia {
                guard let asset = media.first(where: { $0.id == element.mediaID }) else {
                    throw StudioError("Choose an image or video from the media library for this theme object.")
                }
                guard asset.isMovie == (element.elementKind == .video) else {
                    throw StudioError(element.elementKind == .video ? "A video object must show a video." : "An image object must show an image.")
                }
            }
        }
    }

    /// Applying produces the same object IDs on each render, so a preview update never restarts an animation.
    func applying(to slide: StudioSlide) -> StudioSlide {
        let slots = elements.filter { $0.elementKind == .text }
        let art = elements.filter { $0.elementKind != .text }
        let artIDs = Set(art.map(\.id))
        let source = slide.objects.filter { object in
            object.elementKind == .text || (object.themeDecoration != true && !artIDs.contains(object.id))
        }
        let sourceText = source.filter { $0.elementKind == .text && $0.hidden != true }
        let textCount = sourceText.count
        var renderedIDs = Dictionary(uniqueKeysWithValues: art.map { ($0.id, slide.id + ":theme:" + $0.id) })
        for (slot, original) in zip(slots, sourceText) { renderedIDs[slot.id] = original.id }
        var textIndex = 0
        var result = slide
        result.objects = source.map { original in
            guard original.elementKind == .text, original.hidden != true, !slots.isEmpty else { return original }
            let slot = min(textIndex, slots.count - 1)
            var styled = slots[slot]
            styled.id = original.id
            styled.text = original.text
            styled.groupID = original.groupID
            if styled.visibility == nil {
                styled.visibility = original.visibility
            } else {
                // A repeated slot's self-reference follows the words in that particular box.
                var references = renderedIDs
                references[slots[slot].id] = original.id
                styled.remapVisibilityReferences(using: references)
            }
            // Extra text boxes share the last slot in reading order rather than covering each other.
            if slot == slots.count - 1, textCount > slots.count {
                let count = textCount - slot
                let height = styled.boxHeight / Double(count)
                let firstY = styled.y - styled.boxHeight / 2 + height / 2
                styled.y = min(1, max(0, firstY + Double(textIndex - slot) * height))
                styled.height = max(0.01, height)
                styled.fontSize = min(styled.fontSize, max(8, height * 1080 * 0.72))
            }
            textIndex += 1
            return styled
        }
        for element in art {
            var decoration = element
            decoration.id = renderedIDs[element.id]!
            decoration.remapVisibilityReferences(using: renderedIDs)
            decoration.themeDecoration = true
            decoration.groupID = nil
            result.objects.append(decoration)
        }
        result.backgroundColor = backgroundColor
        result.backgroundOpacity = backgroundColor == nil ? nil : backgroundOpacity
        return result
    }

    /// Sets the Media a slide starts, when the operator applies media actions with a layout.
    func applyingMediaAction(to slide: StudioSlide) -> StudioSlide {
        var result = slide
        if let design = mediaActionDesign {
            result.theme = design
            result.backgroundMediaID = nil
            result.triggersTheme = true
        } else if let asset = mediaActionAssetID {
            result.backgroundMediaID = asset
        }
        return result
    }

    func applying(to cue: LiveCue) -> LiveCue {
        var result = cue
        result.slide = applying(to: cue.slide)
        let used = Set(result.slide.objects.flatMap(\.referencedMediaIDs))
        var seen = Set<String>()
        let images = ((cue.objectMedia ?? []) + media).filter {
            used.contains($0.id) && seen.insert($0.id).inserted
        }
        result.objectMedia = images.isEmpty ? nil : images
        return result
    }
}

extension StudioSession {
    var availablePresentationThemes: [PresentationTheme] { presentationThemeLibrary ?? PresentationTheme.starters }

    var recentPresentationThemes: [PresentationTheme] {
        let themes = availablePresentationThemes
        return (recentThemeIDs ?? []).compactMap { id in themes.first { $0.id == id } }
    }

    var selectedPresentationTheme: PresentationTheme? {
        guard let editedThemeGalleryID else { return nil }
        let layouts = presentationThemes(in: editedThemeGalleryID)
        return layouts.first { $0.id == selectedThemeID } ?? layouts.first
    }

    var selectedThemeElement: SlideObject? {
        // Older layouts use nil to select their first text slot. An explicit empty ID clears the inspector.
        guard let theme = selectedPresentationTheme, selectedThemeElementID != "" else { return nil }
        return theme.elements.first { $0.id == selectedThemeElementID } ?? theme.elements.first { $0.elementKind == .text } ?? theme.elements.first
    }

    func validatePresentationThemes() throws {
        var themeIDs = Set<String>()
        let galleries = availableThemeGalleries
        let galleryIDs = Set(galleries.map(\.id))
        guard galleryIDs.count == galleries.count, galleryIDs.contains(PresentationThemeGallery.defaultID) else {
            throw StudioError("The theme library contains an invalid set of galleries.")
        }
        for gallery in galleries {
            try StudioValidation.name(gallery.id, "Gallery ID")
            try StudioValidation.name(gallery.name, "Gallery name")
        }
        for theme in availablePresentationThemes {
            guard themeIDs.insert(theme.id).inserted else { throw StudioError("The theme library contains duplicate IDs.") }
            guard galleryIDs.contains(theme.resolvedGalleryID) else { throw StudioError("A layout refers to a missing gallery.") }
            try theme.validate()
            for image in theme.media { try image.validateImage() }
        }
    }

    func presentationTheme(_ id: String) throws -> PresentationTheme {
        guard let theme = availablePresentationThemes.first(where: { $0.id == id }) else {
            throw StudioError("That presentation theme is no longer in the library.")
        }
        return theme
    }

    mutating func storePresentationTheme(_ theme: PresentationTheme) throws {
        try theme.validate()
        var library = availablePresentationThemes
        if let index = library.firstIndex(where: { $0.id == theme.id }) { library[index] = theme }
        else { library.append(theme) }
        presentationThemeLibrary = library
    }
}
