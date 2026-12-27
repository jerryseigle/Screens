import Foundation

enum ItemKind: String, Codable, CaseIterable {
    case song, scripture, announcement, message
}

enum AnnouncementMode: String, Codable, CaseIterable {
    case automatic, include, exclude

    init(included: Bool, inheriting defaultValue: Bool) {
        if included == defaultValue { self = .automatic }
        else { self = included ? .include : .exclude }
    }

    func includes(default defaultValue: Bool) -> Bool {
        switch self {
        case .automatic: defaultValue
        case .include: true
        case .exclude: false
        }
    }
}

enum SlideTheme: String, Codable, CaseIterable {
    case aurora, gathering, ember, ocean, dusk, forest, ink
}

enum TextAnimation: String, Codable, CaseIterable {
    case none, fade, rise, zoom, slide
}

enum SlideTypeface: String, Codable, CaseIterable {
    case sans, serif, rounded, monospaced
}

enum SlideElementKind: String, Codable, CaseIterable {
    case text, rectangle, ellipse, image, video
    case triangle, rightTriangle = "right_triangle", rhombus, polygon, star, arrow, doubleArrow = "double_arrow", line
    /// A camera or capture card, like ProPresenter's Video Input.
    case videoInput = "video_input"
    /// A web page, like ProPresenter's Web fill.
    case web
    /// A shape drawn point by point with the pen tool.
    case path

    /// Kinds drawn as a filled outline. Text, images and videos draw their contents instead.
    var isShape: Bool { ![.text, .image, .video, .videoInput, .web].contains(self) }
    /// Kinds whose box shows content from outside the slide: a photo, video, camera or web page.
    var showsSource: Bool { [.image, .video, .videoInput, .web].contains(self) }
    /// Photos and videos show a media library asset in their box.
    var showsMedia: Bool { self == .image || self == .video }
    var displayName: String {
        switch self {
        case .rightTriangle: "Right triangle"
        case .doubleArrow: "Double arrow"
        case .videoInput: "Live video"
        default: rawValue.capitalized
        }
    }
}

enum SlideTextAlignment: String, Codable, CaseIterable {
    case left, center, right
}

enum SlideFontWeight: String, Codable, CaseIterable {
    case regular, medium, semibold, bold, heavy
}

/// Positions are fractions of the canvas (1920 × 1080, or a stage layout's own size), measured from its upper-left corner.
/// The position marks the object center. Higher z values draw above lower values.
struct SlideObject: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var text: String
    var x = 0.5
    var y = 0.5
    var z = 0
    var color = "#FFFFFF"
    var fontSize = 72.0
    var animation = TextAnimation.none
    var duration = 0.5
    var typeface: SlideTypeface?
    // Optional fields keep existing services and their original text metrics intact.
    var kind: SlideElementKind?
    var mediaID: String?
    var width: Double?
    var height: Double?
    var angle: Double?
    var opacity: Double?
    var alignment: SlideTextAlignment?
    var weight: SlideFontWeight?
    var hidden: Bool?
    var fontFamily: String?
    var groupID: String?
    var themeDecoration: Bool?
    var style: ObjectStyle?
    /// The points of a shape drawn with the pen tool.
    var pathPoints: [PathPoint]?
    /// Show the object only when these conditions are met.
    var visibility: ObjectVisibility?
    /// A name the operator gives the object, such as Translation. A stage layout box can show the words of the live
    /// slide's object with this name.
    var name: String?
    /// Formatting on parts of the words: bold, italic, colors, sizes and fonts.
    var spans: [TextSpan]?

    var elementKind: SlideElementKind { kind ?? .text }
    /// Library media the object shows: its own photo or video, and a media fill.
    var referencedMediaIDs: [String] {
        [mediaID, style?.text("fill_media_id")].compactMap { $0 }.filter { !$0.isEmpty }
    }
    var boxWidth: Double { width ?? (elementKind == .text ? 0.93 : 0.30) }
    var boxHeight: Double { height ?? 0.28 }

    enum CodingKeys: String, CodingKey {
        case id, text, x, y, z, color, animation, duration, typeface, kind, width, height, angle, opacity, alignment, weight, hidden, style
        case themeDecoration = "theme_decoration"
        case mediaID = "media_id"
        case fontFamily = "font_family"
        case groupID = "group_id"
        case fontSize = "font_size"
        case pathPoints = "path_points"
        case visibility, spans
        case name = "object_name"
    }
}

/// Existing callers and legacy service documents used text-only objects.
typealias TextObject = SlideObject

struct StudioSlide: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var label: String
    var theme: SlideTheme
    var objects: [SlideObject]
    var backgroundMediaID: String?
    var stageNotes: String?
    var chords: String?
    // Older files stored a theme on every slide, even when it was repeated automatically.
    var triggersTheme: Bool? = true
    var transitionOverrides: CueTransitionOverrides?
    var announcementMode: AnnouncementMode?
    var autoAdvanceSeconds: Double?
    /// A color drawn on the slide layer, above Media and behind the slide's objects.
    var backgroundColor: String?
    var backgroundOpacity: Double?
    /// Steps that run each time the slide goes live, such as changing the Look or starting a timer.
    var actions: [ShowAction]?
    /// The song section this slide belongs to, such as Verse 1 or Chorus.
    var groupID: String?
    /// Objects that wait for Next presses before they appear, in order. Next shows the next build before moving on.
    var builds: [SlideBuild]?
    /// A disabled slide stays in its presentation but never goes live; Next and auto-advance pass over it.
    var disabled: Bool?
    /// Where the slide goes when it is taken for the service. Nil goes to every following display.
    var destination: SlideDestination?
    /// A letter, A to Z, pressed in Run to show this slide, as ProPresenter's slide Hot Key does. Unique in its presentation.
    var hotKey: String?

    var hasAssignedMedia: Bool { backgroundMediaID != nil || triggersTheme != false }
    var text: String { objects.filter { $0.elementKind == .text && $0.hidden != true }.map(\.text).joined(separator: "\n") }
}

struct ServiceItem: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var title: String
    var section: String
    var kind: ItemKind
    var slides: [StudioSlide]
    var songCredits: SongCredits?
    var transitionOverrides: CueTransitionOverrides?
    var announcementMode: AnnouncementMode?
    var loopsSlides = false
    /// Guide lines placed in the slide editor, shown on every slide of this presentation.
    var guides: [PlacedGuide]?
    /// Song sections such as Verse 1 and Chorus, and running orders built from them.
    var sections: [SongSection]?
    var arrangements: [SongArrangement]?
    var arrangementID: String?
    /// The key the chords are written in, and the key the band plays.
    var chartKey: String?
    var playingKey: String?
    /// When each slide comes in the song's recording, for Director.
    var timing: SongTiming?
    /// A place kept in the service order for something to fill later.
    var placeholder: Bool?
    /// Notes for the whole presentation, such as "Pastor prays after the last chorus". Stage layouts can show them.
    var notes: String?

    var playsAsAnnouncement: Bool { announcementMode == .include }

    func playsAsAnnouncement(_ slide: StudioSlide) -> Bool {
        (slide.announcementMode ?? .automatic).includes(default: playsAsAnnouncement)
    }

    func includesInAnnouncements(_ slide: StudioSlide) -> Bool {
        // Older imports used the announcement content type for generic service items.
        // Suggest those items in the composer while keeping their original Run destination.
        let suggested = (announcementMode ?? .automatic).includes(default: kind == .announcement)
        return (slide.announcementMode ?? .automatic).includes(default: suggested)
    }
}

extension ServiceItem {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        title = try fields.decode(String.self, forKey: .title)
        section = try fields.decode(String.self, forKey: .section)
        kind = try fields.decode(ItemKind.self, forKey: .kind)
        slides = try fields.decode([StudioSlide].self, forKey: .slides)
        songCredits = try fields.decodeIfPresent(SongCredits.self, forKey: .songCredits)
        loopsSlides = try fields.decodeIfPresent(Bool.self, forKey: .loopsSlides) ?? false
        transitionOverrides = try fields.decodeIfPresent(CueTransitionOverrides.self, forKey: .transitionOverrides)
        announcementMode = try fields.decodeIfPresent(AnnouncementMode.self, forKey: .announcementMode)
        guides = try fields.decodeIfPresent([PlacedGuide].self, forKey: .guides)
        sections = try? fields.decodeIfPresent([SongSection].self, forKey: .sections)
        arrangements = try? fields.decodeIfPresent([SongArrangement].self, forKey: .arrangements)
        arrangementID = try? fields.decodeIfPresent(String.self, forKey: .arrangementID)
        chartKey = try? fields.decodeIfPresent(String.self, forKey: .chartKey)
        playingKey = try? fields.decodeIfPresent(String.self, forKey: .playingKey)
        timing = try? fields.decodeIfPresent(SongTiming.self, forKey: .timing)
        placeholder = try? fields.decodeIfPresent(Bool.self, forKey: .placeholder)
        notes = try? fields.decodeIfPresent(String.self, forKey: .notes)
        var previousTheme: SlideTheme?
        for index in slides.indices {
            let theme = slides[index].theme
            if slides[index].triggersTheme == nil {
                slides[index].triggersTheme = previousTheme != theme
            }
            previousTheme = theme
        }
    }
}

struct SongCredits: Codable, Equatable {
    var authors: [String]
    var copyright: String?
    var ccliNumber: String?
    var source: String
    var licenseNumber: String?
    var sourceFooter: String?

    /// The credit line linked text shows: writers, copyright and the song and license numbers.
    var displayLine: String {
        if let sourceFooter, !sourceFooter.isEmpty { return sourceFooter }
        var parts: [String] = []
        if !authors.isEmpty { parts.append(authors.joined(separator: ", ")) }
        if let copyright, !copyright.isEmpty { parts.append("© " + copyright) }
        if let ccliNumber, !ccliNumber.isEmpty { parts.append("CCLI Song # " + ccliNumber) }
        if let licenseNumber, !licenseNumber.isEmpty { parts.append("CCLI License # " + licenseNumber) }
        return parts.joined(separator: " · ")
    }
}

struct ServicePlan: Identifiable, Codable, Equatable {
    var id: String
    var scheduledDate: String?
    var version = 1
    var title: String
    var items: [ServiceItem]
    var media: [MediaAsset] = []

    enum CodingKeys: String, CodingKey { case id, scheduledDate, version, title, items, media }

    init(version: Int = 1, id: String = UUID().uuidString, scheduledDate: String? = nil,
         title: String, items: [ServiceItem], media: [MediaAsset] = []) {
        self.id = id
        self.scheduledDate = scheduledDate
        self.version = version
        self.title = title
        self.items = items
        self.media = media
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        scheduledDate = try values.decodeIfPresent(String.self, forKey: .scheduledDate)
        version = try values.decode(Int.self, forKey: .version)
        title = try values.decode(String.self, forKey: .title)
        items = try values.decode([ServiceItem].self, forKey: .items)
        media = try values.decodeIfPresent([MediaAsset].self, forKey: .media) ?? []
    }
}

/// Sending a slide takes a value snapshot. Editing the service afterwards cannot alter the output.
struct LiveCue: Codable, Equatable {
    var serviceID: String?
    var itemID: String
    var itemTitle: String
    var slide: StudioSlide
    var backgroundOnly: Bool
    var takeID = UUID().uuidString
    var backgroundMedia: MediaAsset?
    var objectMedia: [MediaAsset]?
    var mediaHidden: Bool?
    var restoreTextOnStep: Bool?
    var transitionOverrides: CueTransitionOverrides?
    var itemKind: ItemKind?
    var followsServiceTiming: Bool?
    var hasExplicitDestination: Bool?
    /// How many of the slide's builds are showing.
    var buildStep: Int?
    /// A camera, NDI source or app window playing on the Video layer.
    var liveSource: LiveSourceRef?

    /// A cue that shows a live picture on the Video layer.
    static func video(_ source: LiveSourceRef) -> LiveCue {
        var cue = LiveCue(itemID: source.inputID.map { "video-input:" + $0 } ?? "live-source", itemTitle: source.name,
                          slide: StudioSlide(label: source.name, theme: .ink, objects: []), backgroundOnly: true)
        cue.liveSource = source
        return cue
    }
}

struct StudioOutput: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var live: LiveCue?
    var channels: OutputChannels?
    var look: OutputLook?
    var announcementPlayback: ServicePlaybackPosition?
    /// The screen this output belongs on, as computer ID / display key from the cloud setup. The computer
    /// with that display puts the output there when Screens opens. Set from any computer, including from home.
    var assignedScreen: String?
    /// The computer this display belongs to until it has a screen: the one being run when it was added. Nil shows it on
    /// every computer with the workspace.
    var computer: String?

    func playbackSlideID(in service: ServicePlan) -> String? {
        if let announcementPlayback, announcementPlayback.serviceID == service.id { return announcementPlayback.slideID }
        return cue(in: service)?.slide.id
    }

    func cue(in service: ServicePlan) -> LiveCue? {
        live?.serviceID == service.id ? live : nil
    }
}

struct StudioSession: Codable, Equatable {
    var service: ServicePlan
    var outputs: [StudioOutput]
    var selectedItemID: String?
    var selectedSlideID: String?
    var selectedOutputID: String?
    var presentationThemeLibrary: [PresentationTheme]?
    var themeGalleryLibrary: [PresentationThemeGallery]?
    var selectedThemeGalleryID: String?
    var selectedThemeID: String?
    var selectedThemeElementID: String?
    var themeEditorPreview: Bool?
    var archivedServices: [ServicePlan]?
    var savedPresentations: [LibraryPresentation]?
    var savedLooks: [DisplayLookPreset]?
    var activeLookPresetID: String?
    var servicePlayback: ServicePlaybackPosition?
    /// Layouts applied most recently, newest first.
    var recentThemeIDs: [String]?
    /// Whether applying a layout also applies its media action. Defaults to true.
    var appliesThemeMediaActions: Bool?
    /// The style copied with Copy Style, kept for Paste Style.
    var copiedObjectStyle: SlideObject?
    /// Timers, macros, messages, overlays and the other settings a church keeps from week to week.
    var show: ShowSetup?
    /// Running timers and other live show state. Not saved, like live display content.
    var showLive: ShowLive?

    mutating func repairSelection() {
        let item = service.items.first { $0.id == selectedItemID } ?? service.items.first
        selectedItemID = item?.id
        selectedSlideID = (item?.slides.first { $0.id == selectedSlideID } ?? item?.slides.first)?.id
        selectedOutputID = (outputs.first { $0.id == selectedOutputID } ?? outputs.first)?.id
    }

    func persisted() -> StudioSession {
        var copy = self
        copy.servicePlayback = nil
        copy.showLive = nil
        for index in copy.outputs.indices {
            copy.outputs[index].live = nil
            copy.outputs[index].channels = nil
            copy.outputs[index].announcementPlayback = nil
        }
        return copy
    }
}

struct StudioError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum StudioJSON {
    static func dictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StudioError("The result must be an object.")
        }
        return object
    }

    static func decode<T: Decodable>(_ type: T.Type, from object: Any) throws -> T {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw StudioError("Supply a valid JSON object.")
        }
        do {
            return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
        } catch {
            throw StudioError("The supplied values do not match the expected \(T.self) format.")
        }
    }
}

extension ServicePlan {
    func validate(previousMedia: [MediaAsset] = []) throws {
        guard version == 1 else { throw StudioError("This presentation format is not supported.") }
        try StudioValidation.name(id, "Service ID")
        if let scheduledDate, ServiceSchedule.date(scheduledDate) == nil {
            throw StudioError("Use a scheduled date such as 2026-11-29.")
        }
        try StudioValidation.name(title, "Service title")
        var identifiers = Set<String>()
        func claim(_ id: String) throws {
            guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  identifiers.insert(id).inserted else {
                throw StudioError("Each presentation, slide and text object needs a unique identifier.")
            }
        }
        var mediaIDs = Set<String>()
        let libraryChanged = media != previousMedia
        let previousByID = libraryChanged ? Dictionary(uniqueKeysWithValues: previousMedia.map { ($0.id, $0) }) : [:]
        var uniquePhotos = Set<Data>()
        for asset in media {
            try claim(asset.id)
            mediaIDs.insert(asset.id)
            try StudioValidation.name(asset.name, "Image name")
            try asset.transition?.validate()
            if libraryChanged {
                let previous = previousByID[asset.id]
                if previous?.mimeType != asset.mimeType || previous?.data != asset.data || previous?.path != asset.path { try asset.validateImage() }
                guard asset.isLinked || asset.cloudMissing == true || uniquePhotos.insert(asset.data).inserted else { throw StudioError("This file contains duplicate copies of the same image.") }
            }
        }
        for item in items {
            try claim(item.id)
            try StudioValidation.name(item.title, "Presentation title")
            try StudioValidation.name(item.section, "Service section")
            try PlacedGuide.validate(item.guides ?? [])
            try item.transitionOverrides?.validate()
            for slide in item.slides {
                try claim(slide.id)
                try StudioValidation.name(slide.label, "Slide label")
                if let seconds = slide.autoAdvanceSeconds { try SlideTiming.validate(seconds) }
                try StudioValidation.background(color: slide.backgroundColor, opacity: slide.backgroundOpacity)
                try slide.transitionOverrides?.validate()
                if let mediaID = slide.backgroundMediaID, !mediaIDs.contains(mediaID) {
                    throw StudioError("The slide references an image that is missing from this service.")
                }
                for object in slide.objects {
                    try claim(object.id)
                    try StudioValidation.object(object)
                    if let fill = object.style?.text("fill_media_id"), !fill.isEmpty, !media.contains(where: { $0.id == fill }) {
                        throw StudioError("The slide contains a media fill that is missing from the service media.")
                    }
                    if object.elementKind.showsMedia {
                        guard let asset = media.first(where: { $0.id == object.mediaID }) else {
                            throw StudioError("The slide contains an image or video that is missing from the service media.")
                        }
                        // Older services may hold an image object that shows a video, so only video objects are checked.
                        if object.elementKind == .video && !asset.isMovie {
                            throw StudioError("A video object must show a video from the media library.")
                        }
                    }
                }
            }
        }
    }
}

enum StudioValidation {
    static func name(_ value: String, _ field: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioError("\(field) cannot be empty.")
        }
    }

    static func object(_ object: TextObject) throws {
        guard (0...1).contains(object.x), (0...1).contains(object.y) else {
            throw StudioError("X and Y must be between 0 and 1.")
        }
        guard (-10000...10000).contains(object.z), (8...400).contains(object.fontSize),
              (0...30).contains(object.duration) else {
            throw StudioError("Check the text size (8–400), depth (−10000–10000) and animation duration (0–30 seconds).")
        }
        guard object.color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else {
            throw StudioError("Use a six-digit hex color, such as #FFFFFF.")
        }
        guard (0.01...2).contains(object.boxWidth), (0.01...2).contains(object.boxHeight),
              (-180...180).contains(object.angle ?? 0), (0...1).contains(object.opacity ?? 1) else {
            throw StudioError("Check the object dimensions, rotation and opacity.")
        }
        try object.visibility?.validate()
        if object.elementKind == .path {
            try PathPoint.validate(object.pathPoints ?? [])
        } else if object.pathPoints != nil {
            throw StudioError("Only a path object has points.")
        }
        try object.style?.validate()
    }

    static func background(color: String?, opacity: Double?) throws {
        if let color, color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) == nil {
            throw StudioError("Use a six-digit hex color for the background, such as #000000.")
        }
        guard (0...1).contains(opacity ?? 1) else { throw StudioError("Background opacity must be between 0 and 1.") }
    }
}
