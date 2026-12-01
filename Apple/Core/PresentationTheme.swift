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
        let needed = Set(elements.compactMap(\.mediaID) + [mediaActionAssetID].compactMap { $0 })
        var collected = Set<String>()
        media = (media + assets).filter { needed.contains($0.id) && collected.insert($0.id).inserted }
    }

    func validate() throws {
        try StudioValidation.name(id, "Theme ID")
        try StudioValidation.name(name, "Theme name")
        var ids = Set<String>()
        let imageIDs = Set(media.map(\.id))
        let actionID = mediaActionAssetID
        guard imageIDs.count == media.count,
              imageIDs == Set(elements.compactMap(\.mediaID) + [actionID].compactMap { $0 }),
              media.allSatisfy({ !$0.isMovie || $0.id == actionID }) else {
            throw StudioError("Theme artwork must use still images from the media library.")
        }
        if mediaAction != nil, mediaActionDesign == nil, actionID == nil || !imageIDs.contains(actionID!) {
            throw StudioError("Choose a built-in design or a library item for the layout's media action.")
        }
        try StudioValidation.background(color: backgroundColor, opacity: backgroundOpacity)
        for element in elements {
            try StudioValidation.name(element.id, "Theme object ID")
            guard ids.insert(element.id).inserted else { throw StudioError("Theme object IDs must be unique.") }
            try StudioValidation.object(element)
            if element.elementKind == .image && !imageIDs.contains(element.mediaID ?? "") {
                throw StudioError("Choose an image from the media library for this theme object.")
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
        let textCount = source.filter { $0.elementKind == .text && $0.hidden != true }.count
        var textIndex = 0
        var result = slide
        result.objects = source.map { original in
            guard original.elementKind == .text, original.hidden != true, !slots.isEmpty else { return original }
            let slot = min(textIndex, slots.count - 1)
            var styled = slots[slot]
            styled.id = original.id
            styled.text = original.text
            styled.groupID = original.groupID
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
            decoration.id = slide.id + ":theme:" + element.id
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
        let used = Set(result.slide.objects.compactMap(\.mediaID))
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
        guard let theme = selectedPresentationTheme else { return nil }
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
