import CoreFoundation
import Foundation

/// One stored value of an object style option.
enum StyleValue: Codable, Equatable {
    case number(Double), flag(Bool), text(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? container.decode(Double.self) { self = .number(number) }
        else { self = .text(try container.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .number(let number): try container.encode(number)
        case .flag(let flag): try container.encode(flag)
        case .text(let text): try container.encode(text)
        }
    }
}

/// Fill, outline, shadow, typography and build settings beyond an object's text, color and geometry.
/// Every option is described once in `ObjectStyleOptions`. Commands, validation and saved files use those names.
struct ObjectStyle: Codable, Equatable {
    private(set) var values: [String: StyleValue] = [:]

    init() {}
    init(from decoder: Decoder) throws { values = try decoder.singleValueContainer().decode([String: StyleValue].self) }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    var isEmpty: Bool { values.isEmpty }
    mutating func set(_ name: String, _ value: StyleValue?) { values[name] = value }

    func number(_ name: String) -> Double? { if case .number(let value) = values[name] { return value }; return nil }
    func flag(_ name: String) -> Bool { if case .flag(let value) = values[name] { return value }; return false }
    func text(_ name: String) -> String? { if case .text(let value) = values[name] { return value }; return nil }
    func choice<T: RawRepresentable>(_ name: String, _ fallback: T) -> T where T.RawValue == String {
        text(name).flatMap(T.init(rawValue:)) ?? fallback
    }

    func validate() throws {
        for (name, value) in values {
            guard let option = ObjectStyleOptions.byName[name] else { throw StudioError("“\(name)” is not an object style option.") }
            try option.check(value)
        }
    }
}

enum ObjectFillKind: String, CaseIterable { case none, solid, linear, radial }
enum OutlineStyle: String, CaseIterable { case solid, dashed, dotted }
enum TextCapitalization: String, CaseIterable { case none, allCaps = "all_caps", titleCase = "title_case", startCase = "start_case", lowercase }
enum TextScaling: String, CaseIterable { case none, container, textUp = "text_up", textDown = "text_down", textUpDown = "text_up_down" }
enum LineTransform: String, CaseIterable {
    case none, removeLineReturns = "remove_line_returns", replaceLineReturns = "replace_line_returns"
    case oneWordPerLine = "one_word_per_line", oneCharacterPerLine = "one_character_per_line"
}
enum TextVerticalAlignment: String, CaseIterable { case top, middle, bottom }
enum TextBaseline: String, CaseIterable { case normal, superscript, `subscript` }
enum TextListStyle: String, CaseIterable { case none, bullet, number, letter, dash }
enum TextScrollDirection: String, CaseIterable { case none, left, right, up, down }
enum LinkedText: String, CaseIterable {
    case none, time, timeSeconds = "time_seconds", time24 = "time_24h", date, dateLong = "date_long", weekday
    case slideLabel = "slide_label", presentationTitle = "presentation_title", serviceTitle = "service_title", songCredits = "song_credits"

    /// Values that change while a slide is on screen are drawn by the renderer. The rest are filled in when the slide is taken.
    var isClock: Bool { [.time, .timeSeconds, .time24, .date, .dateLong, .weekday].contains(self) }
}

struct StyleOption {
    enum Kind {
        case number(ClosedRange<Double>, whole: Bool)
        case flag, color
        case choice([String])
        case text(maxLength: Int)
    }
    enum Section: String { case shape, text, build }

    let name: String
    let kind: Kind
    let section: Section
    let summary: String

    var field: CommandField {
        switch kind {
        case .number(let range, let whole):
            return CommandField(name, whole ? "integer" : "number", summary, required: false, min: range.lowerBound, max: range.upperBound)
        case .flag: return CommandField(name, "boolean", summary, required: false)
        case .color: return CommandField(name, "string", summary + " Six-digit RGB color starting with #. An empty string clears it.", required: false)
        case .choice(let choices): return CommandField(name, "string", summary, required: false, choices: choices)
        case .text(let length): return CommandField(name, "string", summary + " Up to \(length) characters.", required: false)
        }
    }

    /// Converts a command argument. Nil clears the option.
    func value(from raw: Any) throws -> StyleValue? {
        let problem = StudioError("Check the value for \(name).")
        let isBoolean = CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID()
        let value: StyleValue
        switch kind {
        case .number:
            guard !isBoolean, let number = raw as? NSNumber else { throw problem }
            value = .number(number.doubleValue)
        case .flag:
            guard let flag = raw as? Bool else { throw problem }
            value = .flag(flag)
        case .color, .choice, .text:
            guard let text = raw as? String else { throw problem }
            if text.isEmpty { return nil }
            value = .text(text)
        }
        try check(value)
        return value
    }

    func check(_ value: StyleValue) throws {
        let problem = StudioError("Check the value for \(name).")
        switch (kind, value) {
        case (.number(let range, let whole), .number(let number)):
            guard range.contains(number), !whole || number.rounded() == number else {
                throw StudioError("\(name) must be between \(range.lowerBound.formatted()) and \(range.upperBound.formatted()).")
            }
        case (.flag, .flag): break
        case (.color, .text(let text)):
            guard text.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else {
                throw StudioError("Use a six-digit hex color for \(name), such as #FFFFFF.")
            }
        case (.choice(let choices), .text(let text)):
            guard choices.contains(text) else { throw StudioError("Choose one of \(choices.joined(separator: ", ")) for \(name).") }
        case (.text(let length), .text(let text)):
            guard text.count <= length else { throw problem }
        default: throw problem
        }
    }
}

enum ObjectStyleOptions {
    private static func choices<T: RawRepresentable & CaseIterable>(_ type: T.Type) -> [String] where T.RawValue == String {
        T.allCases.map(\.rawValue)
    }
    private static func pixels(_ upper: Double) -> StyleOption.Kind { .number(0...upper, whole: false) }
    private static let angle = StyleOption.Kind.number(0...360, whole: false)
    private static let fraction = StyleOption.Kind.number(0...1, whole: false)

    static let all: [StyleOption] = [
        // Shape
        StyleOption(name: "fill_style", kind: .choice(choices(ObjectFillKind.self)), section: .shape,
                    summary: "Fill: none, a solid color, or a linear or radial gradient. A shape without fill settings uses its color. A text box or image draws the fill behind its box."),
        StyleOption(name: "fill_color", kind: .color, section: .shape, summary: "Fill color, and the first color of a gradient. Defaults to the object's color."),
        StyleOption(name: "fill_color_2", kind: .color, section: .shape, summary: "Second gradient color."),
        StyleOption(name: "fill_angle", kind: angle, section: .shape, summary: "Linear gradient direction in degrees. 0 runs left to right and 90 top to bottom."),
        StyleOption(name: "fill_opacity", kind: fraction, section: .shape, summary: "Fill opacity from 0 to 1. Defaults to 1."),
        StyleOption(name: "stroke_width", kind: pixels(100), section: .shape, summary: "Outline width in pixels on the 1920 × 1080 canvas. 0 removes the outline."),
        StyleOption(name: "stroke_color", kind: .color, section: .shape, summary: "Outline color. Defaults to white."),
        StyleOption(name: "stroke_style", kind: .choice(choices(OutlineStyle.self)), section: .shape, summary: "Outline pattern."),
        StyleOption(name: "shadow_enabled", kind: .flag, section: .shape, summary: "Draw a shadow behind the object's shape or box."),
        StyleOption(name: "shadow_color", kind: .color, section: .shape, summary: "Shadow color. Defaults to black."),
        StyleOption(name: "shadow_opacity", kind: fraction, section: .shape, summary: "Shadow opacity from 0 to 1. Defaults to 0.5."),
        StyleOption(name: "shadow_angle", kind: angle, section: .shape, summary: "Direction the shadow falls in degrees. 0 is right and 90 is down. Defaults to 90."),
        StyleOption(name: "shadow_distance", kind: pixels(200), section: .shape, summary: "Shadow offset in pixels. Defaults to 8."),
        StyleOption(name: "shadow_blur", kind: pixels(200), section: .shape, summary: "Shadow softness in pixels. Defaults to 12."),
        StyleOption(name: "feather", kind: pixels(300), section: .shape, summary: "Softens the object's edges by this many pixels."),
        StyleOption(name: "corner_radius", kind: pixels(540), section: .shape, summary: "Rounds the corners of a rectangle, text box or image, in pixels."),
        StyleOption(name: "flip_horizontal", kind: .flag, section: .shape, summary: "Mirror the object left to right."),
        StyleOption(name: "flip_vertical", kind: .flag, section: .shape, summary: "Mirror the object top to bottom."),
        StyleOption(name: "polygon_sides", kind: .number(3...12, whole: true), section: .shape, summary: "Sides of a polygon or points of a star. Defaults to 5."),
        StyleOption(name: "star_inner_radius", kind: .number(0.1...0.9, whole: false), section: .shape, summary: "A star's inner points as a fraction of its outer radius. Defaults to 0.45."),
        StyleOption(name: "locked", kind: .flag, section: .shape, summary: "Prevent moving, resizing and rotating until unlocked."),
        StyleOption(name: "keep_proportions", kind: .flag, section: .shape, summary: "Changing the width or height alone keeps the width-to-height ratio."),
        // Text
        StyleOption(name: "italic", kind: .flag, section: .text, summary: "Italic text."),
        StyleOption(name: "underline", kind: .flag, section: .text, summary: "Underlined text."),
        StyleOption(name: "strikethrough", kind: .flag, section: .text, summary: "Struck-through text."),
        StyleOption(name: "capitalization", kind: .choice(choices(TextCapitalization.self)), section: .text,
                    summary: "Change the displayed case without changing the stored words. Title case capitalizes major words; start case capitalizes every word."),
        StyleOption(name: "scaling", kind: .choice(choices(TextScaling.self)), section: .text,
                    summary: "Fit text to its box: container resizes the box to the text, text_up enlarges text to fill the box, text_down shrinks text that overflows, text_up_down does both."),
        StyleOption(name: "line_transform", kind: .choice(choices(LineTransform.self)), section: .text,
                    summary: "Rearrange the displayed lines: remove line returns, replace them with line_return_replacement, or show one word or one character per line."),
        StyleOption(name: "line_return_replacement", kind: .text(maxLength: 12), section: .text, summary: "Text placed between lines when line_transform is replace_line_returns. Defaults to “ / ”."),
        StyleOption(name: "vertical_alignment", kind: .choice(choices(TextVerticalAlignment.self)), section: .text, summary: "Vertical position of the text in a box with a set height. Defaults to middle."),
        StyleOption(name: "baseline", kind: .choice(choices(TextBaseline.self)), section: .text, summary: "Raise or lower the text as superscript or subscript."),
        StyleOption(name: "character_spacing", kind: .number(-20...100, whole: false), section: .text, summary: "Extra space between characters in pixels."),
        StyleOption(name: "line_height", kind: .number(0.5...3, whole: false), section: .text, summary: "Line height as a multiple of the font size. Defaults to 1."),
        StyleOption(name: "line_spacing", kind: .number(-100...300, whole: false), section: .text, summary: "Extra space between lines in pixels."),
        StyleOption(name: "paragraph_spacing", kind: pixels(400), section: .text, summary: "Extra space after each paragraph in pixels."),
        StyleOption(name: "margin_left", kind: pixels(500), section: .text, summary: "Space between the box's left edge and its text in pixels."),
        StyleOption(name: "margin_top", kind: pixels(500), section: .text, summary: "Space between the box's top edge and its text in pixels."),
        StyleOption(name: "margin_right", kind: pixels(500), section: .text, summary: "Space between the box's right edge and its text in pixels."),
        StyleOption(name: "margin_bottom", kind: pixels(500), section: .text, summary: "Space between the box's bottom edge and its text in pixels."),
        StyleOption(name: "text_background_color", kind: .color, section: .text, summary: "Highlight color behind the characters of each line."),
        StyleOption(name: "text_background_opacity", kind: fraction, section: .text, summary: "Highlight opacity from 0 to 1. Defaults to 1."),
        StyleOption(name: "lines_only", kind: .flag, section: .text, summary: "Draw the object's fill only behind each line of text instead of behind the whole box."),
        StyleOption(name: "text_stroke_width", kind: pixels(40), section: .text, summary: "Outline around each character in pixels. 0 removes it."),
        StyleOption(name: "text_stroke_color", kind: .color, section: .text, summary: "Character outline color. Defaults to black."),
        StyleOption(name: "text_shadow_enabled", kind: .flag, section: .text,
                    summary: "Draw the text shadow. Text without this setting keeps the standard soft shadow; false removes it."),
        StyleOption(name: "text_shadow_color", kind: .color, section: .text, summary: "Text shadow color. Defaults to black."),
        StyleOption(name: "text_shadow_opacity", kind: fraction, section: .text, summary: "Text shadow opacity from 0 to 1. Defaults to 0.65."),
        StyleOption(name: "text_shadow_angle", kind: angle, section: .text, summary: "Direction the text shadow falls in degrees. 0 is right and 90 is down. Defaults to 90."),
        StyleOption(name: "text_shadow_distance", kind: pixels(100), section: .text, summary: "Text shadow offset in pixels. Defaults to 2."),
        StyleOption(name: "text_shadow_blur", kind: pixels(100), section: .text, summary: "Text shadow softness in pixels. Defaults to 3."),
        StyleOption(name: "list_style", kind: .choice(choices(TextListStyle.self)), section: .text, summary: "Start each line with a bullet, number, letter or dash."),
        StyleOption(name: "scroll_direction", kind: .choice(choices(TextScrollDirection.self)), section: .text, summary: "Scroll the text continuously across its box, like a ticker."),
        StyleOption(name: "scroll_speed", kind: .number(5...2000, whole: false), section: .text, summary: "Scrolling speed in pixels per second. Defaults to 120."),
        StyleOption(name: "linked_text", kind: .choice(choices(LinkedText.self)), section: .text,
                    summary: "Show live information instead of the typed words: the time or date, the slide label, the presentation or service title, or the song's credits."),
        // Build
        StyleOption(name: "build_delay", kind: .number(0...60, whole: false), section: .build, summary: "Seconds to wait after the slide is shown before the entrance starts."),
        StyleOption(name: "exit_animation", kind: .choice(TextAnimation.allCases.map(\.rawValue)), section: .build, summary: "Effect used when the object leaves after exit_after seconds."),
        StyleOption(name: "exit_duration", kind: .number(0...30, whole: false), section: .build, summary: "Exit effect duration in seconds. Defaults to 0.5."),
        StyleOption(name: "exit_after", kind: .number(0...3600, whole: false), section: .build,
                    summary: "Seconds after the entrance finishes before the object leaves. Unset keeps it until the slide changes.")
    ]

    static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
    static let names = Set(all.map(\.name))

    static let resetField = CommandField("reset_style", "array", "Style option names to return to their defaults, or [\"all\"].", required: false, items: ["type": "string"])

    /// The command inputs for every style option.
    static let fields = all.map(\.field) + [resetField]

    /// How a saved style is reported. It uses the same names the edit commands accept.
    static let schema: JSONRecord = {
        var properties: JSONRecord = [:]
        for option in all {
            var entry = option.field.schema
            if case .color = option.kind { entry["description"] = option.summary }
            properties[option.name] = entry
        }
        return ["type": "object", "description": "Fill, outline, shadow, typography and build settings. Change them with the same names on the edit commands.",
                "properties": properties, "required": [String](), "additionalProperties": false]
    }()

    static func apply(_ args: CommandValues, to style: inout ObjectStyle?) throws {
        var updated = style ?? ObjectStyle()
        if let reset = args.raw["reset_style"] as? [String] {
            for name in reset {
                if name == "all" { updated = ObjectStyle(); continue }
                guard names.contains(name) else { throw StudioError("“\(name)” is not an object style option.") }
                updated.set(name, nil)
            }
        }
        for option in all {
            guard let raw = args.raw[option.name] else { continue }
            updated.set(option.name, try option.value(from: raw))
        }
        style = updated.isEmpty ? nil : updated
    }
}

extension SlideObject {
    var styling: ObjectStyle { style ?? ObjectStyle() }
    var isLocked: Bool { styling.flag("locked") }

    /// What can be copied from one object and pasted onto another: everything except content and position.
    mutating func pasteStyle(from source: SlideObject) {
        color = source.color
        opacity = source.opacity
        animation = source.animation
        duration = source.duration
        var copied = source.styling
        // A pasted style never locks or unlocks the destination.
        copied.set("locked", style?.values["locked"])
        style = copied.isEmpty ? nil : copied
        guard elementKind == .text, source.elementKind == .text else { return }
        fontSize = source.fontSize
        typeface = source.typeface
        fontFamily = source.fontFamily
        weight = source.weight
        alignment = source.alignment
    }
}

extension StudioSlide {
    /// Fills in linked text that stays the same while the slide is on screen.
    func resolvingLinkedText(presentation: ServiceItem?, serviceTitle: String) -> StudioSlide {
        var result = self
        for index in result.objects.indices {
            guard let link = result.objects[index].style?.text("linked_text").flatMap(LinkedText.init(rawValue:)), !link.isClock else { continue }
            switch link {
            case .slideLabel: result.objects[index].text = label
            case .presentationTitle: result.objects[index].text = presentation?.title ?? result.objects[index].text
            case .serviceTitle: result.objects[index].text = serviceTitle
            case .songCredits:
                if let credits = presentation?.songCredits?.displayLine, !credits.isEmpty { result.objects[index].text = credits }
            default: break
            }
            // The words are now fixed, so the renderer does not need to look them up again.
            result.objects[index].style?.set("linked_text", nil)
        }
        return result
    }
}
