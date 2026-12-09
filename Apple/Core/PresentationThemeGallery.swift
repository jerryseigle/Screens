import Foundation

struct PresentationThemeGallery: Identifiable, Codable, Equatable {
    static let defaultID = "gallery-general"
    static let general = Self(id: defaultID, name: "General")

    var id = UUID().uuidString
    var name: String
}

extension StudioSession {
    /// Every gallery, including Stage layouts, which is always there so the stage designer can open before the first
    /// stage layout is made.
    var availableThemeGalleries: [PresentationThemeGallery] {
        let galleries = themeGalleryLibrary ?? [.general]
        return galleries.contains { $0.id == ShowGalleries.stage.id } ? galleries : galleries + [ShowGalleries.stage]
    }

    func presentationThemes(in galleryID: String) -> [PresentationTheme] {
        availablePresentationThemes.filter { $0.resolvedGalleryID == galleryID }
    }

    func themeGalleryIndex(_ id: String) throws -> Int {
        guard let index = availableThemeGalleries.firstIndex(where: { $0.id == id }) else {
            throw StudioError("Choose a gallery from the theme library.")
        }
        return index
    }

    func themeGalleryName(_ proposed: String, except id: String? = nil) throws -> String {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        try StudioValidation.name(name, "Gallery name")
        guard !availableThemeGalleries.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw StudioError("A theme gallery with that name already exists.")
        }
        return name
    }

    /// The theme editor always shows one gallery. Without a choice it shows the first.
    mutating func openThemeGallery(_ requested: String?) throws {
        if let requested { _ = try themeGalleryIndex(requested) }
        guard let id = requested ?? availableThemeGalleries.first?.id, selectedThemeGalleryID != id else { return }
        selectedThemeGalleryID = id
        selectedThemeID = presentationThemes(in: id).first?.id
        selectedThemeElementID = nil
    }

    /// The gallery the theme editor shows, including before the editor has been opened in this session.
    var editedThemeGalleryID: String? {
        let galleries = availableThemeGalleries
        return galleries.first { $0.id == selectedThemeGalleryID }?.id ?? galleries.first?.id
    }

    /// The first layout a display or saved Look still depends on.
    func assignedPresentationTheme(in galleryID: String) -> PresentationTheme? {
        presentationThemes(in: galleryID).first { usesPresentationTheme($0.id) }
    }

    mutating func selectThemeLayout(_ theme: PresentationTheme, element: String? = nil) {
        selectedThemeGalleryID = theme.resolvedGalleryID
        selectedThemeID = theme.id
        selectedThemeElementID = element
    }
}
