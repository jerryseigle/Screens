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
    init(_ values: [String: StyleValue]) { self.values = values }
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

/// How a shape or text box is filled. Media, live video and web fills show that source clipped to the shape,
/// like ProPresenter's fill types.
enum ObjectFillKind: String, CaseIterable {
    case none, solid, linear, radial, media, videoInput = "video_input", web
    /// Live information, like ProPresenter's Current Slide Image, Next Slide Image, Screen Preview, Chord Chart
    /// and Capture Status Color fills. Displays fill them in; the editor shows what they will be.
    case currentSlide = "current_slide", nextSlide = "next_slide", screenPreview = "screen_preview"
    case chordChart = "chord_chart", broadcastStatus = "broadcast_status"
    /// The color of the live slide's section or label, so a stage screen can color a bar by Chorus or Instrumental.
    case sectionColor = "section_color", labelColor = "label_color"
    /// Green while outside timecode arrives, gray while it is stopped, orange when it cannot be heard.
    case timecodeStatus = "timecode_status"
    var showsSource: Bool { ![.none, .solid, .linear, .radial].contains(self) }
    /// The name on screen, in the fill menu and the stage designer's Stage menu.
    var title: String {
        switch self {
        case .videoInput: "Live video"
        case .web: "Web page"
        case .currentSlide: "Current slide picture"
        case .nextSlide: "Next slide picture"
        case .screenPreview: "Display preview"
        case .chordChart: "Chord chart"
        case .broadcastStatus: "Live status color"
        case .sectionColor: "Section color"
        case .labelColor: "Label color"
        case .timecodeStatus: "Timecode status color"
        default: rawValue.capitalized
        }
    }
    var isLiveInformation: Bool { [.currentSlide, .nextSlide, .screenPreview, .chordChart, .broadcastStatus, .sectionColor, .labelColor, .timecodeStatus].contains(self) }
}
enum OutlineStyle: String, CaseIterable { case solid, dashed, dotted }
enum TextCapitalization: String, CaseIterable { case none, allCaps = "all_caps", titleCase = "title_case", startCase = "start_case", lowercase }
enum TextScaling: String, CaseIterable { case none, container, textUp = "text_up", textDown = "text_down", textUpDown = "text_up_down" }
enum LineTransform: String, CaseIterable {
    case none, removeLineReturns = "remove_line_returns", replaceLineReturns = "replace_line_returns"
    case oneWordPerLine = "one_word_per_line", oneCharacterPerLine = "one_character_per_line"
}
enum TextVerticalAlignment: String, CaseIterable { case top, middle, bottom }
/// How a photo or video fills its box: cropped to fill it, shown whole inside it, or stretched to its shape.
enum MediaScaling: String, CaseIterable { case fill, fit, stretch }
/// What a video does when it reaches its end point.
enum VideoEnding: String, CaseIterable { case loop, stop }
enum TextBaseline: String, CaseIterable { case normal, superscript, `subscript` }
enum TextListStyle: String, CaseIterable { case none, bullet, number, letter, dash }
enum TextScrollDirection: String, CaseIterable { case none, left, right, up, down }
/// Information a text box can show in place of typed words. Clocks and live values are drawn by the display;
/// the rest are filled in when the slide is taken. Stage layouts list the live values by group in their Stage menu.
enum LinkedText: String, CaseIterable {
    case none, time, timeSeconds = "time_seconds", time24 = "time_24h", date, dateLong = "date_long", weekday
    case slideLabel = "slide_label", presentationTitle = "presentation_title", serviceTitle = "service_title", songCredits = "song_credits"
    /// Live information for stage layouts and lower thirds, filled in by the display that draws it.
    case timer
    case currentText = "current_text", nextText = "next_text", stageNotes = "stage_notes", currentSection = "current_section", nextSection = "next_section"
    case currentItem = "current_item", nextItem = "next_item", stageMessage = "stage_message", videoCountdown = "video_countdown"
    case videoElapsed = "video_elapsed", musicTrack = "music_track", musicRemaining = "music_remaining", songKey = "song_key", slideNumber = "slide_number"
    case nextStageNotes = "next_stage_notes", currentSlideLabel = "current_slide_label", nextSlideLabel = "next_slide_label"
    case slideCount = "slide_count", slidesRemaining = "slides_remaining", slideAdvance = "slide_advance"
    case sectionProgress = "section_progress", arrangementName = "arrangement_name"
    case currentServiceSection = "current_service_section", nextServiceSection = "next_service_section"
    case syncSong = "sync_song", syncPlayhead = "sync_playhead", syncSectionCall = "sync_section_call"
    case recordingTime = "recording_time", streamTime = "stream_time", timecode
    case ticker, planningCenterItem = "planning_center_item", planningCenterItemTime = "planning_center_item_time"
    case presentationNotes = "presentation_notes", currentSlideElement = "current_slide_element", nextSlideElement = "next_slide_element"

    /// Values that change while a slide is on screen are drawn by the renderer. The rest are filled in when the slide is taken.
    var isClock: Bool { [.time, .timeSeconds, .time24, .date, .dateLong, .weekday, .timecode].contains(self) || isLive }
    /// Values a display looks up from what is live right now.
    var isLive: Bool { ![.none, .time, .timeSeconds, .time24, .date, .dateLong, .weekday, .timecode, .slideLabel, .presentationTitle, .serviceTitle, .songCredits].contains(self) }

    /// The name on screen, in the editors' Linked menu and the stage designer's Stage menu.
    var title: String {
        switch self {
        case .none: "None"
        case .time: "Time"
        case .timeSeconds: "Time with seconds"
        case .time24: "24-hour time"
        case .date: "Date"
        case .dateLong: "Full date"
        case .weekday: "Day of the week"
        case .slideLabel: "Slide label"
        case .presentationTitle: "Presentation title"
        case .serviceTitle: "Service title"
        case .songCredits: "Song credits"
        case .timer: "Timer"
        case .currentText: "Current slide words"
        case .nextText: "Next slide words"
        case .stageNotes: "Stage notes"
        case .nextStageNotes: "Next slide's stage notes"
        case .currentSection: "Current section"
        case .nextSection: "Next section"
        case .sectionProgress: "Section in arrangement"
        case .arrangementName: "Arrangement"
        case .currentItem: "Current presentation"
        case .nextItem: "Next presentation"
        case .currentServiceSection: "Current service section"
        case .nextServiceSection: "Next service section"
        case .stageMessage: "Stage message"
        case .videoCountdown: "Video time left"
        case .videoElapsed: "Video time played"
        case .musicTrack: "Music track"
        case .musicRemaining: "Music time left"
        case .songKey: "Song key"
        case .slideNumber: "Slide number"
        case .currentSlideLabel: "Current slide label"
        case .nextSlideLabel: "Next slide label"
        case .slideCount: "Slide count"
        case .slidesRemaining: "Slides left"
        case .slideAdvance: "Next slide in"
        case .syncSong: "Director song"
        case .syncPlayhead: "Director playback position"
        case .syncSectionCall: "Director section call"
        case .recordingTime: "Recording time"
        case .streamTime: "Stream time"
        case .timecode: "Timecode"
        case .ticker: "Ticker"
        case .planningCenterItem: "Planning Center Live item"
        case .planningCenterItemTime: "Planning Center Live item time"
        case .presentationNotes: "Presentation notes"
        case .currentSlideElement: "Current slide box by name"
        case .nextSlideElement: "Next slide box by name"
        }
    }

    /// What the editors' menus offer. Director's three still work where they are used.
    var isOffered: Bool { DirectorSetup.isOnScreen || ![.syncSong, .syncPlayhead, .syncSectionCall].contains(self) }

    /// Groups for the stage designer's Stage menu, in the order it lists them.
    static let stageGroups: [(title: String, symbol: String, items: [LinkedText])] = [
        ("Slides", "rectangle.on.rectangle", [.currentText, .nextText, .currentSlideElement, .nextSlideElement, .currentSlideLabel, .nextSlideLabel, .slideNumber, .slideCount, .slidesRemaining, .slideAdvance]),
        ("Song", "music.note.list", [.currentSection, .nextSection, .sectionProgress, .arrangementName, .songKey]),
        ("Notes", "note.text", [.stageNotes, .nextStageNotes, .presentationNotes]),
        ("Service", "list.bullet.rectangle", [.currentItem, .nextItem, .currentServiceSection, .nextServiceSection, .serviceTitle]),
        ("Clocks and timers", "clock", [.time, .timeSeconds, .time24, .timer, .timecode, .date]),
        ("Video and music", "play.rectangle", [.videoCountdown, .videoElapsed, .musicTrack, .musicRemaining]),
        ("Director", "metronome", [.syncSong, .syncPlayhead, .syncSectionCall]),
        ("Recording and streaming", "record.circle", [.recordingTime, .streamTime]),
        ("Feeds", "dot.radiowaves.left.and.right", [.ticker, .planningCenterItem, .planningCenterItemTime])
    ]
}

struct StyleOption {
    enum Kind {
        case number(ClosedRange<Double>, whole: Bool)
        case flag, color
        case choice([String])
        case text(maxLength: Int)
    }
    enum Section: String { case shape, text, media, build }

    let name: String
    let kind: Kind
    let section: Section
    let summary: String
    var defaultValue: StyleValue? = nil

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
                    summary: "Fill: none, a solid color, a linear or radial gradient, or a source clipped to the shape: media (an image or video set by fill_media_id), video_input (a camera set by video_input_id) or web (a page set by web_url). Live information fills: current_slide shows what the display is showing, next_slide the next slide in the service, screen_preview another display (fill_output_id), chord_chart the current slide's chords, broadcast_status is red while streaming or recording and gray otherwise, section_color and label_color are the live slide's section or label color, and timecode_status is green while outside timecode arrives, gray while it is stopped, orange when it cannot be heard and dark gray when it is off. A shape without fill settings uses its color. A text box or image draws the fill behind its box."),
        StyleOption(name: "fill_output_id", kind: .text(maxLength: 200), section: .shape,
                    summary: "Display from list_outputs whose picture fills the shape when fill_style is screen_preview."),
        StyleOption(name: "fill_media_id", kind: .text(maxLength: 200), section: .shape,
                    summary: "Image or video from list_media that fills the shape when fill_style is media. media_scaling and the video_ options control it, as for a video object."),
        StyleOption(name: "fill_color", kind: .color, section: .shape, summary: "Fill color, and the first color of a gradient. Defaults to the object's color."),
        StyleOption(name: "fill_color_2", kind: .color, section: .shape, summary: "Second gradient color.", defaultValue: .text("#000000")),
        StyleOption(name: "fill_angle", kind: angle, section: .shape, summary: "Linear gradient direction in degrees. 0 runs left to right and 90 top to bottom.", defaultValue: .number(0)),
        StyleOption(name: "fill_opacity", kind: fraction, section: .shape, summary: "Fill opacity from 0 to 1. Defaults to 1.", defaultValue: .number(1)),
        StyleOption(name: "stroke_width", kind: pixels(100), section: .shape, summary: "Outline width in pixels on the canvas (1920 × 1080, or a stage layout's own size). 0 removes the outline."),
        StyleOption(name: "stroke_color", kind: .color, section: .shape, summary: "Outline color. Defaults to white."),
        StyleOption(name: "stroke_style", kind: .choice(choices(OutlineStyle.self)), section: .shape, summary: "Outline pattern.", defaultValue: .text("solid")),
        StyleOption(name: "shadow_enabled", kind: .flag, section: .shape, summary: "Draw a shadow behind the object's shape or box.", defaultValue: .flag(false)),
        StyleOption(name: "shadow_color", kind: .color, section: .shape, summary: "Shadow color. Defaults to black.", defaultValue: .text("#000000")),
        StyleOption(name: "shadow_opacity", kind: fraction, section: .shape, summary: "Shadow opacity from 0 to 1. Defaults to 0.5.", defaultValue: .number(0.5)),
        StyleOption(name: "shadow_angle", kind: angle, section: .shape, summary: "Direction the shadow falls in degrees. 0 is right and 90 is down. Defaults to 90.", defaultValue: .number(90)),
        StyleOption(name: "shadow_distance", kind: pixels(200), section: .shape, summary: "Shadow offset in pixels. Defaults to 8.", defaultValue: .number(8)),
        StyleOption(name: "shadow_blur", kind: pixels(200), section: .shape, summary: "Shadow softness in pixels. Defaults to 12.", defaultValue: .number(12)),
        StyleOption(name: "feather", kind: pixels(300), section: .shape, summary: "Softens the object's edges by this many pixels.", defaultValue: .number(0)),
        StyleOption(name: "corner_radius", kind: pixels(540), section: .shape, summary: "Rounds the corners of a rectangle, text box or image, in pixels.", defaultValue: .number(0)),
        StyleOption(name: "flip_horizontal", kind: .flag, section: .shape, summary: "Mirror the object left to right.", defaultValue: .flag(false)),
        StyleOption(name: "flip_vertical", kind: .flag, section: .shape, summary: "Mirror the object top to bottom.", defaultValue: .flag(false)),
        StyleOption(name: "polygon_sides", kind: .number(3...12, whole: true), section: .shape, summary: "Sides of a polygon or points of a star. Defaults to 5.", defaultValue: .number(5)),
        StyleOption(name: "star_inner_radius", kind: .number(0.1...0.9, whole: false), section: .shape, summary: "A star's inner points as a fraction of its outer radius. Defaults to 0.45.", defaultValue: .number(0.45)),
        StyleOption(name: "path_open", kind: .flag, section: .shape, summary: "Leave a pen-drawn path open, so it is only an outline from its first point to its last, instead of a closed, filled shape.", defaultValue: .flag(false)),
        StyleOption(name: "locked", kind: .flag, section: .shape, summary: "Prevent moving, resizing and rotating until unlocked.", defaultValue: .flag(false)),
        StyleOption(name: "keep_proportions", kind: .flag, section: .shape, summary: "Changing the width or height alone keeps the width-to-height ratio.", defaultValue: .flag(false)),
        // Text
        StyleOption(name: "italic", kind: .flag, section: .text, summary: "Italic text.", defaultValue: .flag(false)),
        StyleOption(name: "underline", kind: .flag, section: .text, summary: "Underlined text.", defaultValue: .flag(false)),
        StyleOption(name: "strikethrough", kind: .flag, section: .text, summary: "Struck-through text.", defaultValue: .flag(false)),
        StyleOption(name: "capitalization", kind: .choice(choices(TextCapitalization.self)), section: .text,
                    summary: "Change the displayed case without changing the stored words. Title case capitalizes major words; start case capitalizes every word.", defaultValue: .text("none")),
        StyleOption(name: "scaling", kind: .choice(choices(TextScaling.self)), section: .text,
                    summary: "Fit text to its box: container resizes the box to the text, text_up enlarges text to fill the box, text_down shrinks text that overflows, text_up_down does both.", defaultValue: .text("none")),
        StyleOption(name: "line_transform", kind: .choice(choices(LineTransform.self)), section: .text,
                    summary: "Rearrange the displayed lines: remove line returns, replace them with line_return_replacement, or show one word or one character per line.", defaultValue: .text("none")),
        StyleOption(name: "line_return_replacement", kind: .text(maxLength: 12), section: .text, summary: "Text placed between lines when line_transform is replace_line_returns. Defaults to “ / ”.", defaultValue: .text(" / ")),
        StyleOption(name: "vertical_alignment", kind: .choice(choices(TextVerticalAlignment.self)), section: .text, summary: "Vertical position of the text in a box with a set height. Defaults to middle.", defaultValue: .text("middle")),
        StyleOption(name: "baseline", kind: .choice(choices(TextBaseline.self)), section: .text, summary: "Raise or lower the text as superscript or subscript.", defaultValue: .text("normal")),
        StyleOption(name: "character_spacing", kind: .number(-20...100, whole: false), section: .text, summary: "Extra space between characters in pixels.", defaultValue: .number(0)),
        StyleOption(name: "line_height", kind: .number(0.5...3, whole: false), section: .text, summary: "Line height as a multiple of the font size. Defaults to 1.", defaultValue: .number(1)),
        StyleOption(name: "line_spacing", kind: .number(-100...300, whole: false), section: .text, summary: "Extra space between lines in pixels.", defaultValue: .number(0)),
        StyleOption(name: "paragraph_spacing", kind: pixels(400), section: .text, summary: "Extra space after each paragraph in pixels.", defaultValue: .number(0)),
        StyleOption(name: "margin_left", kind: pixels(500), section: .text, summary: "Space between the box's left edge and its text in pixels.", defaultValue: .number(0)),
        StyleOption(name: "margin_top", kind: pixels(500), section: .text, summary: "Space between the box's top edge and its text in pixels.", defaultValue: .number(0)),
        StyleOption(name: "margin_right", kind: pixels(500), section: .text, summary: "Space between the box's right edge and its text in pixels.", defaultValue: .number(0)),
        StyleOption(name: "margin_bottom", kind: pixels(500), section: .text, summary: "Space between the box's bottom edge and its text in pixels.", defaultValue: .number(0)),
        StyleOption(name: "text_background_color", kind: .color, section: .text, summary: "Highlight color behind the characters of each line."),
        StyleOption(name: "text_background_opacity", kind: fraction, section: .text, summary: "Highlight opacity from 0 to 1. Defaults to 1.", defaultValue: .number(1)),
        StyleOption(name: "lines_only", kind: .flag, section: .text, summary: "Draw the object's fill only behind each line of text instead of behind the whole box.", defaultValue: .flag(false)),
        StyleOption(name: "text_stroke_width", kind: pixels(40), section: .text, summary: "Outline around each character in pixels. 0 removes it.", defaultValue: .number(0)),
        StyleOption(name: "text_stroke_color", kind: .color, section: .text, summary: "Character outline color. Defaults to black.", defaultValue: .text("#000000")),
        StyleOption(name: "text_shadow_enabled", kind: .flag, section: .text,
                    summary: "Draw the text shadow. Text without this setting keeps the standard soft shadow; false removes it."),
        StyleOption(name: "text_shadow_color", kind: .color, section: .text, summary: "Text shadow color. Defaults to black.", defaultValue: .text("#000000")),
        StyleOption(name: "text_shadow_opacity", kind: fraction, section: .text, summary: "Text shadow opacity from 0 to 1. Defaults to 0.65.", defaultValue: .number(0.65)),
        StyleOption(name: "text_shadow_angle", kind: angle, section: .text, summary: "Direction the text shadow falls in degrees. 0 is right and 90 is down. Defaults to 90.", defaultValue: .number(90)),
        StyleOption(name: "text_shadow_distance", kind: pixels(100), section: .text, summary: "Text shadow offset in pixels. Defaults to 2.", defaultValue: .number(2)),
        StyleOption(name: "text_shadow_blur", kind: pixels(100), section: .text, summary: "Text shadow softness in pixels. Defaults to 3.", defaultValue: .number(3)),
        StyleOption(name: "list_style", kind: .choice(choices(TextListStyle.self)), section: .text, summary: "Start each line with a bullet, number, letter or dash.", defaultValue: .text("none")),
        StyleOption(name: "scroll_direction", kind: .choice(choices(TextScrollDirection.self)), section: .text, summary: "Scroll the text continuously across its box, like a ticker.", defaultValue: .text("none")),
        StyleOption(name: "scroll_speed", kind: .number(5...2000, whole: false), section: .text, summary: "Scrolling speed in pixels per second. Defaults to 120.", defaultValue: .number(120)),
        StyleOption(name: "linked_text", kind: .choice(choices(LinkedText.self)), section: .text,
                    summary: "Show live information instead of the typed words: the time, date or timecode, the slide label, the presentation or service title, the song's credits, a timer (set linked_timer_id), or for stage layouts the current and next slide's words, labels and stage notes, the words of the current or next slide's object named in linked_element_name, the presentation notes, the slide number, count, slides left and time to the next timed slide, the current and next song section, the section's place in the arrangement and the arrangement's name, the song's key, the current and next presentation and service section, the stage message, the time left in the playing video or music, Director's song, playback position and last section call, the recording and stream time, a ticker (set ticker_source) and Planning Center Live's current item and its time.", defaultValue: .text("none")),
        StyleOption(name: "linked_timer_id", kind: .text(maxLength: 200), section: .text,
                    summary: "Timer from list_timers that the text shows when linked_text is timer."),
        StyleOption(name: "linked_element_name", kind: .text(maxLength: 80), section: .text,
                    summary: "The name of the slide object whose words a box shows when linked_text is current_slide_element or next_slide_element, such as Translation. Name slide objects with object_name."),
        StyleOption(name: "ticker_source", kind: .text(maxLength: 2000), section: .text,
                    summary: "Where a ticker (linked_text ticker) gets its words: an RSS or Atom feed's web address, whose headlines it shows, or a text file's path on this Mac, one item per line. Pair it with scroll_direction left to scroll it."),
        StyleOption(name: "chord_style", kind: .choice(["letters", "nashville"]), section: .text,
                    summary: "How a chord chart fill writes chords: letters such as G and Em, or Nashville numbers such as 1 and 6m.", defaultValue: .text("letters")),
        // Media
        StyleOption(name: "media_scaling", kind: .choice(choices(MediaScaling.self)), section: .media,
                    summary: "How an image or video fills its box: fill crops it to cover the box, fit shows all of it, stretch distorts it to the box. Defaults to fill.", defaultValue: .text("fill")),
        StyleOption(name: "video_ending", kind: .choice(choices(VideoEnding.self)), section: .media,
                    summary: "What a video does at its end point: loop back to its start point, or stop on its last frame. Defaults to loop.", defaultValue: .text("loop")),
        StyleOption(name: "video_start", kind: .number(0...36_000, whole: false), section: .media,
                    summary: "Seconds into the video where playback begins, and where it loops back to. Defaults to 0.", defaultValue: .number(0)),
        StyleOption(name: "video_end", kind: .number(0...36_000, whole: false), section: .media,
                    summary: "Seconds into the video where playback ends. 0 or unset plays to the end of the file.", defaultValue: .number(0)),
        StyleOption(name: "video_rate", kind: .number(0.25...4, whole: false), section: .media, summary: "Playback speed. 1 is normal speed. Defaults to 1.", defaultValue: .number(1)),
        StyleOption(name: "video_input_id", kind: .text(maxLength: 256), section: .media,
                    summary: "Camera or capture device a live video object shows, from list_video_inputs. Empty follows the system's default camera."),
        StyleOption(name: "video_input_mirror", kind: .flag, section: .media, summary: "Mirror a live video left to right, as a selfie view does.", defaultValue: .flag(false)),
        StyleOption(name: "web_url", kind: .text(maxLength: 2048), section: .media,
                    summary: "Address a web object shows. An http or https address; a bare host such as example.com gets https."),
        StyleOption(name: "web_zoom", kind: .number(0.25...4, whole: false), section: .media, summary: "Web page zoom. 1 shows the page at its normal size. Defaults to 1.", defaultValue: .number(1)),
        StyleOption(name: "web_refresh", kind: .number(0...86_400, whole: false), section: .media,
                    summary: "Reload the web page every this many seconds. 0 or unset never reloads it automatically.", defaultValue: .number(0)),
        StyleOption(name: "video_sound", kind: .flag, section: .media,
                    summary: "Play the video's sound through the computer's audio output while the slide is live. Off by default, so the video plays silently.", defaultValue: .flag(false)),
        StyleOption(name: "video_volume", kind: fraction, section: .media, summary: "Volume of the video's sound from 0 to 1 when video_sound is on. Defaults to 1.", defaultValue: .number(1)),
        // Build
        StyleOption(name: "build_delay", kind: .number(0...60, whole: false), section: .build, summary: "Seconds to wait after the slide is shown before the entrance starts.", defaultValue: .number(0)),
        StyleOption(name: "exit_animation", kind: .choice(TextAnimation.allCases.map(\.rawValue)), section: .build, summary: "Effect used when the object leaves after exit_after seconds.", defaultValue: .text("none")),
        StyleOption(name: "exit_duration", kind: .number(0...30, whole: false), section: .build, summary: "Exit effect duration in seconds. Defaults to 0.5.", defaultValue: .number(0.5)),
        StyleOption(name: "exit_after", kind: .number(0...3600, whole: false), section: .build,
                    summary: "Seconds after the entrance finishes before the object leaves. Unset keeps it until the slide changes.")
    ]

    static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
    static let names = Set(all.map(\.name))
    static let defaults: ObjectStyle = {
        var style = ObjectStyle()
        for option in all { style.set(option.name, option.defaultValue) }
        return style
    }()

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
    var effectiveWeight: SlideFontWeight { weight ?? (typeface == .serif ? .medium : .semibold) }
    var entranceDelay: Double { styling.number("build_delay") ?? 0 }
    var exitAnimation: TextAnimation { styling.choice("exit_animation", TextAnimation.none) }
    var exitDuration: Double { styling.number("exit_duration") ?? 0.5 }
    var entranceEnd: Double { entranceDelay + (animation == .none ? 0 : duration) }
    var exitStart: Double? { styling.number("exit_after").map { entranceEnd + $0 } }
    var buildEnd: Double { exitStart.map { $0 + (exitAnimation == .none ? 0 : exitDuration) } ?? entranceEnd }

    /// Values displayed by both inspectors. Missing values mean standard text shadow,
    /// no highlight, no scheduled exit, or no explicit source, as appropriate.
    /// Only the operator's overrides go into a saved slide or layout.
    var inspectorStyle: ObjectStyle {
        var resolved = ObjectStyleOptions.defaults
        let shape = elementKind.isShape
        resolved.set("fill_style", .text(shape || styling.text("fill_color") != nil ? "solid" : "none"))
        resolved.set("fill_color", .text(shape ? color : "#000000"))
        resolved.set("stroke_width", .number(elementKind == .line ? 6 : 0))
        resolved.set("stroke_color", .text(elementKind == .line ? color : "#FFFFFF"))
        for (name, value) in styling.values { resolved.set(name, value) }
        return resolved
    }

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
