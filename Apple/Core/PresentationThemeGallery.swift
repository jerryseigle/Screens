import Foundation

struct PresentationThemeGallery: Identifiable, Codable, Equatable {
    static let defaultID = "gallery-general"
    static let general = Self(id: defaultID, name: "General")

    var id = UUID().uuidString
    var name: String
}

extension StudioSession {
    var availableThemeGalleries: [PresentationThemeGallery] { themeGalleryLibrary ?? [.general] }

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

    mutating func openThemeGallery(_ id: String?) throws {
        if let id { _ = try themeGalleryIndex(id) }
        guard selectedThemeGalleryID != id else { return }
        selectedThemeGalleryID = id
        selectedThemeID = id.flatMap { presentationThemes(in: $0).first?.id }
        selectedThemeElementID = nil
    }

    mutating func selectThemeLayout(_ theme: PresentationTheme, element: String? = nil) {
        selectedThemeGalleryID = theme.resolvedGalleryID
        selectedThemeID = theme.id
        selectedThemeElementID = element
    }
}
