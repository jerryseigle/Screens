import Foundation

/// Slide hot keys: a letter, A to Z, that shows a slide when it is pressed in Run, as ProPresenter's Hot Key does.
/// Each letter belongs to one slide of a presentation. Song sections use Control with a letter instead
/// (Settings › Sections & Labels), so a slide's letter never clashes with a section's.
enum SlideHotKey {
    static let letters = (UnicodeScalar("A").value...UnicodeScalar("Z").value).compactMap { UnicodeScalar($0).map { String(Character($0)) } }

    /// The letter in capitals, nil for an empty value, or an error for anything that is not one letter A to Z.
    static func normalized(_ value: String) throws -> String? {
        let key = value.trimmingCharacters(in: .whitespaces).uppercased()
        if key.isEmpty { return nil }
        guard letters.contains(key) else { throw StudioError("A hot key is one letter, A to Z.") }
        return key
    }
}

extension ServiceItem {
    /// The slide a hot key shows in this presentation.
    func slide(withHotKey key: String) -> StudioSlide? {
        let key = key.uppercased()
        return slides.first { $0.hotKey == key }
    }

    /// Gives a slide its hot key. A letter another slide has is refused unless replace is true, which moves it.
    mutating func setHotKey(_ value: String, forSlideAt index: Int, replace: Bool) throws {
        guard let key = try SlideHotKey.normalized(value) else { slides[index].hotKey = nil; return }
        if let other = slides.indices.first(where: { $0 != index && slides[$0].hotKey == key }) {
            guard replace else {
                throw StudioError("Slide \(other + 1) of \(title) already uses \(key). Choose another letter, or pass replace true to move it to this slide.")
            }
            slides[other].hotKey = nil
        }
        slides[index].hotKey = key
    }
}
