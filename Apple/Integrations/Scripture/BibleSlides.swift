import CoreText
import Foundation
#if canImport(AppKit)
import AppKit
private typealias PlatformFont = NSFont
#else
import UIKit
private typealias PlatformFont = UIFont
#endif

/// Turns a passage into slides made with the Bible template. The same passage and setup always give the same slides, so
/// a slide that is live can be recognized.
@MainActor
enum BibleSlides {
    /// What one slide says.
    private struct Part {
        var text: String
        var verses: [ScriptureVerse]
        /// The last slide of its verse or group of verses, when a long verse needs more than one.
        var ends = true
    }

    static let idPrefix = "scripture|"

    /// The slides of a whole chapter, with the chosen passage's among them. Verses outside the passage are made as if
    /// each slide were chosen by itself, and any slide can start the template's background, because any can be shown first.
    static func chapter(before: [ScriptureVerse], _ passage: ScripturePassage, after: [ScriptureVerse], setup: BibleSetup, template: PresentationTheme,
                        startsMedia: Bool) -> (slides: [StudioSlide], chosen: Range<Int>) {
        let make = { (verses: [ScriptureVerse], reference: String?) in
            slides(verses, reference: reference, setup: setup, template: template, startsMedia: startsMedia, onEverySlide: true)
        }
        let first = make(before, nil), chosen = make(passage.verses, passage.reference)
        return (first + chosen + make(after, nil), first.count..<(first.count + chosen.count))
    }

    static func slides(_ passage: ScripturePassage, setup: BibleSetup, template: PresentationTheme, startsMedia: Bool) -> [StudioSlide] {
        slides(passage.verses, reference: passage.reference, setup: setup, template: template, startsMedia: startsMedia, onEverySlide: false)
    }

    /// Without a passage reference, each slide names its own verses.
    private static func slides(_ verses: [ScriptureVerse], reference passage: String?, setup: BibleSetup, template: PresentationTheme,
                               startsMedia: Bool, onEverySlide: Bool) -> [StudioSlide] {
        let credit = setup.showsTranslation ? BibleTranslation(rawValue: setup.translation)?.abbreviation : nil
        guard let verseID = setup.verseBox(in: template), let box = template.elements.first(where: { $0.id == verseID }) else { return [] }
        let referenceID = setup.referenceBox(in: template)
        let reserves = setup.reference != .none && referenceID == BibleSetup.withVerse
        let parts = divide(verses.filter { !$0.text.isEmpty }, setup: setup, box: box, reservesLine: reserves)
        var pieces: [String: Int] = [:]
        return parts.enumerated().map { index, part in
            let name = range(part.verses), piece = pieces[name, default: 0]
            pieces[name] = piece + 1
            var reference: String? = switch setup.reference {
            case .none: nil
            case .eachVerse: name
            case .passageEach: passage ?? name
            case .passageLast: (passage == nil ? part.ends : index == parts.count - 1) ? passage ?? name : nil
            }
            if let words = reference, let credit { reference = "\(words) \(credit)" }
            // Named for its verses, so it stays the same slide whichever passage is chosen around it.
            let id = idPrefix + [setup.translation, name, String(piece)].joined(separator: "|")
            var slide = StudioSlide(id: id, label: name, theme: .ink,
                                    objects: objects(of: template, slideID: id, verseID: verseID, words: part.text, referenceID: referenceID, reference: reference),
                                    triggersTheme: false)
            slide.backgroundColor = template.backgroundColor
            slide.backgroundOpacity = template.backgroundColor == nil ? nil : template.backgroundOpacity
            // In the service only the first slide starts the template's background, so it plays on while verses change.
            if startsMedia, onEverySlide || index == 0 { slide = template.applyingMediaAction(to: slide) }
            return slide
        }
    }

    /// John 3:16, or John 3:16–18 for verses that share a slide.
    private static func range(_ verses: [ScriptureVerse]) -> String {
        guard let first = verses.first, let last = verses.last else { return "" }
        if first.reference == last.reference { return first.reference }
        let chapter = { (reference: String) in reference.split(separator: ":").first.map(String.init) ?? reference }
        let ending = last.reference.split(separator: " ").last.map(String.init) ?? last.number
        return first.reference + "–" + (chapter(first.reference) == chapter(last.reference) ? last.number : ending)
    }

    private static func objects(of template: PresentationTheme, slideID: String, verseID: String, words: String,
                                referenceID: String?, reference: String?) -> [SlideObject] {
        let ids = Dictionary(uniqueKeysWithValues: template.elements.map { ($0.id, slideID + ":" + $0.id) })
        // The verse comes first and the reference second, so a display's own layout puts each in its place.
        let order = { (object: SlideObject) in object.id == verseID ? 0 : object.id == referenceID ? 1 : 2 }
        let ordered = template.elements.enumerated().sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }.map(\.element)
        return ordered.compactMap { element in
            var object = element
            object.id = ids[element.id]!
            object.groupID = nil
            object.remapVisibilityReferences(using: ids)
            guard element.elementKind == .text else { object.themeDecoration = true; return object }
            if element.id == verseID {
                object.text = words
                object.spans = nil
                if referenceID == BibleSetup.withVerse, let reference {
                    object.text += "\n" + reference
                    object.spans = [TextSpan(start: words.count + 1, length: reference.count, scale: 0.62)]
                }
            } else if element.id == referenceID {
                guard let reference else { return nil }
                object.text = reference
                object.spans = nil
            } else {
                // Other boxes keep words the church wrote, but a box still holding its starting words stays off the screen.
                let starting = ["text", "lyrics", "verse", "reference", "new text", "bible"]
                let words = element.text.lowercased().trimmingCharacters(in: .whitespaces.union(.decimalDigits))
                return element.styling.text("linked_text") == nil && (words.isEmpty || starting.contains(words)) ? nil : object
            }
            // Words that don't fit get smaller rather than being cut off.
            var style = object.styling
            if style.choice("scaling", TextScaling.none) == .none {
                style.set("scaling", .text(TextScaling.textDown.rawValue))
                object.style = style
            }
            return object
        }
    }

    // MARK: Dividing

    /// How small the words may get before a verse goes on to another slide, and how small a full slide may make them.
    private static let smallest = 0.72, comfortable = 0.9

    private static func divide(_ verses: [ScriptureVerse], setup: BibleSetup, box: SlideObject, reservesLine: Bool) -> [Part] {
        let written = { (verse: ScriptureVerse) in setup.showsVerseNumbers ? verse.number + " " + verse.text : verse.text }
        let room = Room(box: box, lines: reservesLine ? 1 : 0)
        var parts: [Part] = []
        for verse in verses {
            let words = written(verse)
            if !setup.breaksOnVerse, var last = parts.last, last.ends {
                let joined = last.text + " " + words
                if room.holds(joined, at: comfortable) {
                    last.text = joined
                    last.verses.append(verse)
                    parts[parts.count - 1] = last
                    continue
                }
            }
            let pieces = split(words, in: room)
            parts += pieces.enumerated().map { Part(text: $1, verses: [verse], ends: $0 == pieces.count - 1) }
        }
        return parts
    }

    /// A long verse in as few even pieces as fit, each ending at punctuation where it can.
    private static func split(_ text: String, in room: Room) -> [String] {
        if room.holds(text, at: smallest) { return [text] }
        let words = text.split(separator: " ").map(String.init)
        for count in 2...12 {
            var pieces: [String] = [], start = 0
            for piece in 1...count {
                var end = piece == count ? words.count : min(words.count, words.count * piece / count)
                if piece < count {
                    // Look a few words either way for a comma or other pause.
                    let reach = max(2, words.count / count / 4)
                    let near = ((end - reach)...(end + reach)).filter { $0 > start && $0 < words.count && ",;:.?!".contains(words[$0 - 1].last ?? " ") }
                    if let pause = near.min(by: { abs($0 - end) < abs($1 - end) }) { end = pause }
                }
                guard end > start else { continue }
                pieces.append(words[start..<end].joined(separator: " "))
                start = end
            }
            if pieces.allSatisfy({ room.holds($0, at: comfortable) }) || count == 12 { return pieces }
        }
        return [text]
    }

    /// Measures words in the template's text box.
    private struct Room {
        let box: SlideObject
        let lines: Int

        func holds(_ text: String, at scale: Double) -> Bool {
            let style = box.styling
            let width = box.boxWidth * 1920 - (style.number("margin_left") ?? 0) - (style.number("margin_right") ?? 0)
            let height = box.boxHeight * 1080 - (style.number("margin_top") ?? 0) - (style.number("margin_bottom") ?? 0)
            let size = box.fontSize * scale
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = max(0, ((style.number("line_height") ?? 1) - 1) * size + (style.number("line_spacing") ?? 0))
            let shown = style.choice("capitalization", TextCapitalization.none) == .none ? text : text.uppercased()
            var attributes: [NSAttributedString.Key: Any] = [.font: font(size), .paragraphStyle: paragraph]
            if let spacing = style.number("character_spacing"), spacing != 0 { attributes[.kern] = spacing }
            let words = NSAttributedString(string: shown, attributes: attributes)
            let needed = CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(words), CFRange(), nil,
                                                                      CGSize(width: max(1, width), height: .greatestFiniteMagnitude), nil)
            return needed.height + Double(lines) * size * 0.9 <= height
        }

        private func font(_ size: Double) -> PlatformFont {
            let weight: PlatformFont.Weight = switch box.effectiveWeight {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            case .heavy: .heavy
            }
            if let family = box.fontFamily, SlideFonts.resolves(family) {
                let traits: [CFString: Any] = [kCTFontWeightTrait: weight.rawValue]
                let named = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family, kCTFontTraitsAttribute: traits] as CFDictionary)
                return CTFontCreateWithFontDescriptor(named, size, nil) as PlatformFont
            }
            return .systemFont(ofSize: size, weight: weight)
        }
    }
}
