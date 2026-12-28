import Foundation

/// What the images and videos in the service say and show, so a slide that is only an image is known as well as one that
/// was typed. PictureReader.swift looks at them; this puts what it saw into the service Director reads.
struct SlidePictures: Equatable {
    struct Reading: Equatable {
        /// The words in it, in reading order.
        var words = ""
        /// What it shows, in a few words. Empty until the AI has looked, or where there is none that can.
        var shows = ""
    }

    /// By media ID.
    var readings: [String: Reading] = [:]

    /// The media a person sees on a slide.
    static func media(on slide: StudioSlide) -> [String] {
        ([slide.backgroundMediaID].compactMap { $0 } + slide.objects.filter { $0.hidden != true }.flatMap(\.referencedMediaIDs)).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Whether the words in a slide's images are part of what it says. The logo in a background behind lyrics isn't.
    static func count(on slide: StudioSlide, in item: ServiceItem) -> Bool {
        item.kind == .message || item.kind == .announcement || HeardWords.normalized(slide.text).count < 3
    }

    /// The item with the words of its images written on their slides, to be read and followed like any others. One that is
    /// still named after a file is called by what its images say or show, because IMG_2041 means nothing to anybody.
    func read(_ item: ServiceItem) -> ServiceItem {
        guard !readings.isEmpty else { return item }
        var item = item
        for index in item.slides.indices where Self.count(on: item.slides[index], in: item) {
            let written = Set(HeardWords.normalized(item.slides[index].text))
            for reading in Self.media(on: item.slides[index]).compactMap({ readings[$0] }) where !Set(HeardWords.normalized(reading.words)).isSubset(of: written) {
                item.slides[index].objects.append(SlideObject(text: reading.words))
            }
        }
        if Self.isFileName(item.title), let slide = item.slides.first(where: { !$0.isDisabled }) {
            let words = HeardWords.split(slide.text)
            let name = words.isEmpty ? shows(slide) ?? "" : words.prefix(6).joined(separator: " ")
            if !name.isEmpty { item.title = name }
        }
        return item
    }

    /// What a slide with hardly any words shows.
    func shows(_ slide: StudioSlide) -> String? {
        guard HeardWords.normalized(slide.text).count < 3 else { return nil }
        let shown = Self.media(on: slide).compactMap { readings[$0]?.shows }.filter { !$0.isEmpty }
        return shown.isEmpty ? nil : shown.joined(separator: ", ")
    }

    /// A title nobody typed, such as IMG_2041, Slide 3, Screenshot 2026-12-20 or flyer_final.png.
    static func isFileName(_ title: String) -> Bool {
        let title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty || title.range(of: #"(\.(png|jpe?g|heic|mov|mp4|m4v|pdf)$)|^(img|dsc|image|slide|screenshot|screen shot|untitled|photo|video|new presentation|presentation)([ _-]*[\d(].*)?$|^[^ ]*_[^ ]*$|^[\d _.()-]+$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
