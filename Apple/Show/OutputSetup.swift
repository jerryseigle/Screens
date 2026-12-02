import Foundation

/// What Show mode leaves open, locks or hides, so a volunteer cannot change the wrong thing during a service.
/// Next, Previous and Clear All always work, and so do MIDI, network and chatbot control.
struct ShowModeProfile: Codable, Equatable {
    enum PartState: String, Codable, CaseIterable { case open, locked, hidden }
    enum Part: String, CaseIterable {
        case editing, serviceOrder = "service_order", library, media, looks, displays, themes, bible, transitions, broadcast, assistant, settings
        case macros, overlays, messages, timers, stage

        var title: String {
            switch self {
            case .editing: "Slide editing"
            case .serviceOrder: "Changing the service order"
            case .library: "Library"
            case .media: "Media bin"
            case .looks: "Changing Looks"
            case .displays: "Display setup"
            case .themes: "Themes"
            case .bible: "Bible"
            case .transitions: "Transitions"
            case .broadcast: "Broadcast"
            case .assistant: "Ask AI"
            case .settings: "Settings pages"
            case .macros: "Macro buttons"
            case .overlays: "Overlay buttons"
            case .messages: "Messages"
            case .timers: "Timers"
            case .stage: "Stage messages"
            }
        }
        /// What a new church gets: running controls open, setup hidden, so a volunteer sees only what they use.
        var standard: PartState {
            switch self {
            case .macros, .overlays, .messages, .timers, .stage, .media, .bible: .open
            case .looks, .serviceOrder: .locked
            default: .hidden
            }
        }
    }

    var parts: [String: PartState] = [:]
    /// Digits the operator types to leave Show mode. Empty leaves it with one click.
    var exitCode = ""
    /// Show a picture of every display down the right side, with a red edge on the ones that are live.
    var multiview = true

    func state(_ part: Part) -> PartState { parts[part.rawValue] ?? part.standard }

    var record: JSONRecord {
        ["parts": Dictionary(uniqueKeysWithValues: Part.allCases.map { ($0.rawValue, state($0).rawValue) }),
         "has_exit_code": !exitCode.isEmpty, "multiview": multiview]
    }
}

/// Settings that belong to one display rather than to what it shows.
struct OutputSettings: Codable, Equatable {
    var shape = ScreenShape()
    /// This display's own transitions. They win over the show's, the presentation's and the slide's.
    var slideTransition: TransitionSpec?
    var mediaTransition: TransitionSpec?
    var ndi = NDIOutputSettings()
    var sdi = SDIOutputSettings()
    /// A canvas whose media this display shows a slice of.
    var canvasID: String?
    /// Pixel size the display is drawn at for NDI, SDI and canvas maths.
    var width = 1920
    var height = 1080

    var record: JSONRecord {
        var result: JSONRecord = ["shape": shape.record, "ndi": ndi.record, "sdi": sdi.record, "width": width, "height": height]
        result["slide_transition"] = slideTransition?.record
        result["media_transition"] = mediaTransition?.record
        result["canvas_id"] = canvasID
        return result
    }
}

/// The part of the picture a display shows, softened edges where projectors overlap, rounded corners and an
/// optional mask picture for an LED wall of any shape. Every output of the display (window, NDI, SDI) uses it.
struct ScreenShape: Codable, Equatable {
    /// The region of the 1920 × 1080 picture this display shows, as fractions. The full picture is 0, 0, 1, 1.
    var regionX = 0.0, regionY = 0.0, regionWidth = 1.0, regionHeight = 1.0
    /// Width of the soft edge on each side, as a fraction of the display.
    var blendLeft = 0.0, blendRight = 0.0, blendTop = 0.0, blendBottom = 0.0
    /// The curve of the soft edge. 1 is straight; projectors usually need about 2.2.
    var blendGamma = 2.2
    /// Rounded corners in pixels on a 1920 × 1080 display.
    var cornerRadius = 0.0
    /// A black-and-white picture: white shows the picture, black hides it.
    var mask: MediaAsset?
    /// Turn the picture upside down or mirror it, for rear projection and ceiling mounts.
    var flipHorizontal = false
    var flipVertical = false

    var isPlain: Bool { self == ScreenShape() }

    func validate() throws {
        let region = [regionX, regionY, regionWidth, regionHeight]
        guard region.allSatisfy({ (0...1).contains($0) }), regionWidth > 0.05, regionHeight > 0.05,
              regionX + regionWidth <= 1.0001, regionY + regionHeight <= 1.0001 else {
            throw StudioError("The shown region must fit inside the picture and be at least 5% wide and tall.")
        }
        guard [blendLeft, blendRight, blendTop, blendBottom].allSatisfy({ (0...0.5).contains($0) }),
              (0.5...4).contains(blendGamma), (0...540).contains(cornerRadius) else {
            throw StudioError("Soft edges are 0 to 0.5 of the display, the curve 0.5 to 4, and corners 0 to 540 pixels.")
        }
        if let mask, mask.isMovie { throw StudioError("Use a picture for the mask.") }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["region": [regionX, regionY, regionWidth, regionHeight],
                                  "blend": ["left": blendLeft, "right": blendRight, "top": blendTop, "bottom": blendBottom],
                                  "blend_gamma": blendGamma, "corner_radius": cornerRadius,
                                  "flip_horizontal": flipHorizontal, "flip_vertical": flipVertical]
        result["mask_media_id"] = mask?.id
        return result
    }
}

struct NDIOutputSettings: Codable, Equatable {
    var enabled = false
    /// The name other computers see, after "Screens".
    var name = ""
    /// Keep transparency, so the words key straight into vMix, OBS or a TriCaster.
    var alpha = false
    var framesPerSecond = 30
    var record: JSONRecord { ["enabled": enabled, "name": name, "alpha": alpha, "fps": framesPerSecond] }
}

struct SDIOutputSettings: Codable, Equatable {
    enum Keying: String, Codable, CaseIterable {
        /// The picture only.
        case none
        /// The card's own keyer puts the words over its input.
        case internalKey = "internal"
        /// Fill on this output and the key (the transparency) on a second output, for a switcher's keyer.
        case fillAndKey = "fill_and_key"
    }
    var enabled = false
    var deviceIndex = 0
    var keyDeviceIndex = 1
    var mode = "1080p2997"
    var keying = Keying.none
    var record: JSONRecord { ["enabled": enabled, "device": deviceIndex, "key_device": keyDeviceIndex, "mode": mode, "keying": keying.rawValue] }
}

/// One picture spread across several displays, such as three LED walls side by side. Each display shows its
/// slice of the canvas's media in step; words, overlays and messages stay on each display.
struct OutputCanvas: Identifiable, Codable, Equatable {
    struct Slice: Codable, Equatable {
        var outputID: String
        /// The slice of the canvas, in canvas pixels.
        var x: Int, y: Int, width: Int, height: Int
        var record: JSONRecord { ["output_id": outputID, "x": x, "y": y, "width": width, "height": height] }
    }
    var id = UUID().uuidString
    var name: String
    var width = 5760
    var height = 1080
    var slices: [Slice] = []
    /// Play the media across the whole canvas. Off, each display plays its own media as usual.
    var spans = true

    func validate() throws {
        try StudioValidation.name(name, "Canvas name")
        guard (320...16_384).contains(width), (180...16_384).contains(height) else { throw StudioError("A canvas is 320 to 16,384 pixels wide and 180 to 16,384 tall.") }
        for slice in slices {
            guard slice.width > 0, slice.height > 0, slice.x >= 0, slice.y >= 0, slice.x + slice.width <= width, slice.y + slice.height <= height else {
                throw StudioError("Each display's slice must fit inside the canvas.")
            }
        }
    }

    var record: JSONRecord { ["id": id, "name": name, "width": width, "height": height, "spans": spans, "slices": slices.map(\.record)] }

    /// Equal slices side by side, one per display: the usual LED wall.
    static func sideBySide(_ outputIDs: [String], width: Int, height: Int) -> [Slice] {
        let count = max(1, outputIDs.count)
        return outputIDs.enumerated().map { index, id in
            let x0 = width * index / count, x1 = width * (index + 1) / count
            return Slice(outputID: id, x: x0, y: 0, width: x1 - x0, height: height)
        }
    }
}

/// A test pattern drawn over everything a display shows, for lining up projectors and checking LED walls.
struct TestPattern: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case bars, grid, crosshatch, gradient, solid, identify, motion, edges
        var title: String {
            switch self {
            case .bars: "Color bars"
            case .grid: "Grid and circles"
            case .crosshatch: "Focus crosshatch"
            case .gradient: "Gray ramp"
            case .solid: "Solid color"
            case .identify: "Display name"
            case .motion: "Moving bar"
            case .edges: "Edge blend check"
            }
        }
    }
    var kind: Kind
    var color = "#FFFFFF"
}

extension StudioSession {
    func outputSettings(_ id: String) -> OutputSettings { showSetup.outputSettings[id] ?? OutputSettings() }
}

extension ShowCommands {
    static let showModeCommands: [CommandDefinition] = [
        CommandDefinition("get_show_mode_profile", "Read what Show mode leaves open, locks or hides, whether leaving it needs a code, and whether it shows the multiview.", [],
                          result: CommandField.structure([CommandField("parts", "object", "Each part of the window and its state: open, locked or hidden."),
                                                          CommandField("has_exit_code", "boolean", "Leaving Show mode needs a code."),
                                                          CommandField("multiview", "boolean", "Show mode shows every display down the side.")]), readOnly: true) { state, _ in
            state.session.showSetup.showMode.record
        },
        CommandDefinition("set_show_mode_profile", "Choose what Show mode leaves open, locks or hides, the code to leave it, and the multiview.",
                          [CommandField("parts", "object", "Parts to change, each to open, locked or hidden: " + ShowModeProfile.Part.allCases.map(\.rawValue).joined(separator: ", ") + ".", required: false),
                           CommandField("exit_code", "string", "Digits needed to leave Show mode. An empty string removes the code.", required: false),
                           CommandField("multiview", "boolean", "Show every display down the side.", required: false),
                           CommandField("reset", "boolean", "Return every part to the standard choice first.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            var profile = state.session.showSetup.showMode
            if args.flag("reset") { profile.parts = [:] }
            for (name, value) in args.raw["parts"] as? JSONRecord ?? [:] {
                guard ShowModeProfile.Part(rawValue: name) != nil, let raw = value as? String, let choice = ShowModeProfile.PartState(rawValue: raw) else {
                    throw StudioError("Set each part to open, locked or hidden.")
                }
                profile.parts[name] = choice
            }
            if let code = args.optionalString("exit_code") {
                guard code.isEmpty || (code.count <= 8 && code.allSatisfy(\.isNumber)) else { throw StudioError("Use up to 8 digits for the code.") }
                profile.exitCode = code
            }
            if let multiview = args.optionalFlag("multiview") { profile.multiview = multiview }
            state.session.showSetup.showMode = profile
            return ["ok": true]
        }
    ]

    static let outputSettingsCommands: [CommandDefinition] = [
        CommandDefinition("get_output_settings", "Read a display's own settings: screen shaping, its transitions, NDI and SDI output, canvas and size.", [PresentationCommands.outputID],
                          result: CommandField.structure([CommandField("settings", "object", "The display's settings.")]), readOnly: true) { state, args in
            _ = try state.session.outputIndex(args.string("output_id"))
            return ["settings": state.session.outputSettings(args.string("output_id")).record]
        },
        CommandDefinition("set_screen_shape", "Shape a display's picture: show only part of it (two projectors sharing a wide picture), soften edges where projectors overlap, round the corners, mask it with a picture, or flip it.",
                          [PresentationCommands.outputID,
                           CommandField("region", "array", "Shown part of the picture as [x, y, width, height] fractions. [0, 0, 1, 1] is all of it; [0, 0, 0.55, 1] the left 55%.", required: false, items: ["type": "number"]),
                           CommandField("blend_left", "number", "Soft edge on the left, as a fraction of the display width.", required: false, min: 0, max: 0.5),
                           CommandField("blend_right", "number", "Soft edge on the right.", required: false, min: 0, max: 0.5),
                           CommandField("blend_top", "number", "Soft edge at the top.", required: false, min: 0, max: 0.5),
                           CommandField("blend_bottom", "number", "Soft edge at the bottom.", required: false, min: 0, max: 0.5),
                           CommandField("blend_gamma", "number", "Curve of the soft edge. 1 is straight; projectors usually need about 2.2.", required: false, min: 0.5, max: 4),
                           CommandField("corner_radius", "number", "Rounded corners in pixels on a 1920 × 1080 display.", required: false, min: 0, max: 540),
                           CommandField("mask_media_id", "string", "A black-and-white picture from list_media; white shows the picture. An empty string removes it.", required: false),
                           CommandField("flip_horizontal", "boolean", "Mirror the picture, for rear projection.", required: false),
                           CommandField("flip_vertical", "boolean", "Turn the picture upside down, for a ceiling mount.", required: false),
                           CommandField("reset", "boolean", "Return the display to the whole, plain picture first.", required: false)],
                          result: CommandField.structure([CommandField("shape", "object", "The display's shape.")]), draftEdit: true) { state, args in
            let id = args.string("output_id")
            _ = try state.session.outputIndex(id)
            var settings = state.session.outputSettings(id)
            var shape = args.flag("reset") ? ScreenShape() : settings.shape
            if let region = args.raw["region"] as? [NSNumber] {
                guard region.count == 4 else { throw StudioError("Give the region as [x, y, width, height].") }
                (shape.regionX, shape.regionY, shape.regionWidth, shape.regionHeight) = (region[0].doubleValue, region[1].doubleValue, region[2].doubleValue, region[3].doubleValue)
            }
            if let value = args.optionalNumber("blend_left") { shape.blendLeft = value }
            if let value = args.optionalNumber("blend_right") { shape.blendRight = value }
            if let value = args.optionalNumber("blend_top") { shape.blendTop = value }
            if let value = args.optionalNumber("blend_bottom") { shape.blendBottom = value }
            if let value = args.optionalNumber("blend_gamma") { shape.blendGamma = value }
            if let value = args.optionalNumber("corner_radius") { shape.cornerRadius = value }
            if let value = args.optionalFlag("flip_horizontal") { shape.flipHorizontal = value }
            if let value = args.optionalFlag("flip_vertical") { shape.flipVertical = value }
            if let mask = args.optionalString("mask_media_id") {
                if mask.isEmpty { shape.mask = nil } else {
                    guard let asset = state.session.service.media.first(where: { $0.id == mask && !$0.isMovie }) else { throw StudioError("Choose a picture from this service's media for the mask.") }
                    shape.mask = asset
                }
            }
            try shape.validate()
            settings.shape = shape
            state.session.showSetup.outputSettings[id] = settings
            return ["shape": shape.record]
        },
        CommandDefinition("set_output_transitions", "Give a display its own transitions. They win over the show's, the presentation's and the slide's. Omit a kind to leave it, or set inherit to follow the others again.",
                          [PresentationCommands.outputID,
                           CommandField("slide", schema: PresentationCommands.transitionSpecSchema, required: false),
                           CommandField("media", schema: PresentationCommands.transitionSpecSchema, required: false),
                           CommandField("inherit", "array", "Kinds that follow the others again: slide, media.", required: false, items: ["type": "string", "enum": ["slide", "media"]])],
                          result: CommandField.structure([CommandField("settings", "object", "The display's settings.")]), draftEdit: true) { state, args in
            let id = args.string("output_id")
            _ = try state.session.outputIndex(id)
            var settings = state.session.outputSettings(id)
            if let slide = args.raw["slide"] as? JSONRecord { settings.slideTransition = try PresentationCommands.transitionSpec(slide) }
            if let media = args.raw["media"] as? JSONRecord { settings.mediaTransition = try PresentationCommands.transitionSpec(media) }
            for kind in args.strings("inherit") ?? [] {
                if kind == "slide" { settings.slideTransition = nil } else { settings.mediaTransition = nil }
            }
            state.session.showSetup.outputSettings[id] = settings
            return ["settings": settings.record]
        },
        CommandDefinition("set_output_size", "Set the pixel size a display is drawn at for NDI and SDI output and canvases.",
                          [PresentationCommands.outputID, CommandField("width", "integer", "Width in pixels.", min: 320, max: 7680), CommandField("height", "integer", "Height in pixels.", min: 180, max: 4320)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let id = args.string("output_id")
            _ = try state.session.outputIndex(id)
            var settings = state.session.outputSettings(id)
            settings.width = args.integer("width", default: 1920)
            settings.height = args.integer("height", default: 1080)
            state.session.showSetup.outputSettings[id] = settings
            return ["ok": true]
        },
        CommandDefinition("set_ndi_output", "Send a display to the network as an NDI source other computers can receive, such as vMix, OBS or a switcher. With alpha the picture keeps its transparency, so words key straight in.",
                          [PresentationCommands.outputID, CommandField("enabled", "boolean", "Send this display over NDI."),
                           CommandField("name", "string", "Source name after Screens, such as Stream. Defaults to the display's name.", required: false),
                           CommandField("alpha", "boolean", "Keep transparency for keying.", required: false),
                           CommandField("fps", "integer", "Frames per second.", required: false, min: 10, max: 60)],
                          result: CommandField.structure([CommandField("ndi", "object", "NDI settings.")]), draftEdit: true) { state, args in
            let id = args.string("output_id")
            let index = try state.session.outputIndex(id)
            var settings = state.session.outputSettings(id)
            settings.ndi.enabled = args.flag("enabled")
            if let name = args.optionalString("name") { settings.ndi.name = name.trimmingCharacters(in: .whitespaces) }
            if settings.ndi.name.isEmpty { settings.ndi.name = state.session.outputs[index].name }
            if let alpha = args.optionalFlag("alpha") { settings.ndi.alpha = alpha }
            if let fps = args.optionalNumber("fps") { settings.ndi.framesPerSecond = Int(fps) }
            state.session.showSetup.outputSettings[id] = settings
            return ["ndi": settings.ndi.record]
        },
        CommandDefinition("set_sdi_output", "Send a display to a Blackmagic DeckLink or UltraStudio output over SDI, optionally with its keyer or as fill and key on two outputs.",
                          [PresentationCommands.outputID, CommandField("enabled", "boolean", "Send this display over SDI."),
                           CommandField("device", "integer", "Output number from list_sdi_devices.", required: false, min: 0, max: 31),
                           CommandField("key_device", "integer", "Second output for fill_and_key.", required: false, min: 0, max: 31),
                           CommandField("mode", "string", "Video mode, such as 1080p2997, 1080i5994, 1080p25 or 2160p2997.", required: false),
                           CommandField("keying", "string", "none, internal (the card's keyer) or fill_and_key (two outputs).", required: false, choices: SDIOutputSettings.Keying.allCases.map(\.rawValue))],
                          result: CommandField.structure([CommandField("sdi", "object", "SDI settings.")]), draftEdit: true) { state, args in
            let id = args.string("output_id")
            _ = try state.session.outputIndex(id)
            var settings = state.session.outputSettings(id)
            settings.sdi.enabled = args.flag("enabled")
            if let device = args.optionalNumber("device") { settings.sdi.deviceIndex = Int(device) }
            if let device = args.optionalNumber("key_device") { settings.sdi.keyDeviceIndex = Int(device) }
            if let mode = args.optionalString("mode") { settings.sdi.mode = mode }
            if let keying = args.optionalString("keying").flatMap(SDIOutputSettings.Keying.init(rawValue:)) { settings.sdi.keying = keying }
            if settings.sdi.keying == .fillAndKey, settings.sdi.keyDeviceIndex == settings.sdi.deviceIndex { throw StudioError("Fill and key need two different outputs.") }
            state.session.showSetup.outputSettings[id] = settings
            return ["sdi": settings.sdi.record]
        },
        CommandDefinition("set_test_pattern", "Show a test pattern over everything on a display, for lining up projectors or checking an LED wall. Off takes it down; Clear All also takes it down.",
                          [CommandField("output_id", "string", "One display. Omit for every display.", required: false),
                           CommandField("pattern", "string", "Pattern, or off.", choices: ["off"] + TestPattern.Kind.allCases.map(\.rawValue)),
                           CommandField("color", "string", "Color for the solid pattern.", required: false)],
                          result: PresentationCommands.ack) { state, args in
            let ids = try args.optionalString("output_id").map { [state.session.outputs[try state.session.outputIndex($0)].id] } ?? state.session.outputs.map(\.id)
            let pattern = TestPattern.Kind(rawValue: args.string("pattern")).map { TestPattern(kind: $0, color: args.string("color", default: "#FFFFFF")) }
            for id in ids { state.session.live.testPatterns[id] = pattern }
            return ["ok": true]
        },
        CommandDefinition("list_test_patterns", "List test pattern kinds and which displays show one now.", [],
                          result: CommandField.structure([CommandField("patterns", "array", "Kinds.", items: ["type": "object"]), CommandField("showing", "object", "Display IDs mapped to the pattern they show.")]), readOnly: true) { state, _ in
            ["patterns": TestPattern.Kind.allCases.map { ["id": $0.rawValue, "title": $0.title] },
             "showing": state.session.live.testPatterns.mapValues(\.kind.rawValue)]
        }
    ]

    static let stageCommands: [CommandDefinition] = [
        CommandDefinition("list_stage_layouts", "List stage layouts: theme layouts in the Stage layouts gallery that show live information for the band or speaker. Each display can show one instead of the audience picture.", [],
                          result: CommandField.structure([CommandField("layouts", "array", "Stage layouts with the displays using each.", items: ["type": "object"])]), readOnly: true) { state, _ in
            let layouts = state.session.presentationThemes(in: ShowGalleries.stage.id)
            return ["layouts": layouts.map { layout in
                ["layout_id": layout.id, "name": layout.name, "output_ids": state.session.outputs.filter { $0.look?.stageLayoutID == layout.id }.map(\.id)]
            }]
        },
        CommandDefinition("create_stage_layout", "Make a stage layout from a ready-made design, then refine it in the theme editor with open_theme_gallery. band shows the current and next words with the section and chords; speaker shows notes, the clock and a timer; lyrics shows big current and next words; multiview shows every display.",
                          [CommandField("name", "string", "Layout name."), CommandField("design", "string", "Starting design.", choices: StageStarters.designs),
                           CommandField("timer_id", "string", "Timer for the speaker design.", required: false)],
                          result: CommandField.structure([CommandField("layout_id", "string", "The new layout.")]), draftEdit: true) { state, args in
            state.session.ensureGallery(ShowGalleries.stage)
            var layout = StageStarters.layout(args.string("design"), outputs: state.session.outputs.map(\.id), timerID: args.optionalString("timer_id"))
            layout.name = args.string("name")
            layout.galleryID = ShowGalleries.stage.id
            try state.session.storePresentationTheme(layout)
            return ["layout_id": layout.id]
        },
        CommandDefinition("create_lower_third", "Make a lower-third design in the Lower thirds gallery: a bar that slides in with an accent and the words over it. With output_id, that display uses it for songs and Scripture (or the kinds given) with words only during songs, so a stream shows lyrics and verses as lower thirds while announcements keep their own design.",
                          [CommandField("name", "string", "Design name."), CommandField("style", "string", "bar: a full-width bar; card: a rounded card at the left; clean: words with a soft shadow and no bar.", choices: ["bar", "card", "clean"]),
                           CommandField("accent", "string", "Six-digit accent color.", required: false),
                           CommandField("output_id", "string", "Use it on this display right away.", required: false),
                           CommandField("kinds", "array", "With output_id: the kinds of presentation shown as lower thirds. Defaults to song and scripture.", required: false,
                                        items: ["type": "string", "enum": ItemKind.allCases.map(\.rawValue)])],
                          result: CommandField.structure([CommandField("layout_id", "string", "The new design.")]), draftEdit: true) { state, args in
            state.session.ensureGallery(ShowGalleries.lowerThirds)
            let id = UUID().uuidString
            let accent = args.string("accent", default: "#0A84FF")
            var words = SlideObject(id: id + "-words", text: "Lyrics", x: 0.5, y: 0.86, fontSize: 52, width: 0.84, height: 0.12, alignment: .left, weight: .semibold)
            words.animation = .rise
            words.style = ObjectStyle(["scaling": .text(TextScaling.textDown.rawValue), "text_shadow_blur": .number(6)])
            var elements: [SlideObject] = []
            switch args.string("style") {
            case "card":
                var card = SlideObject(id: id + "-card", text: "", x: 0.32, y: 0.86, z: -1, color: "#0B0F14", kind: .rectangle, width: 0.6, height: 0.15, opacity: 0.88)
                card.style = ObjectStyle(["corner_radius": .number(20)]); card.animation = .slide
                var stripe = SlideObject(id: id + "-accent", text: "", x: 0.025, y: 0.86, color: accent, kind: .rectangle, width: 0.01, height: 0.11)
                stripe.animation = .slide
                words.x = 0.33; words.width = 0.54
                elements = [card, stripe, words]
            case "clean":
                words.alignment = .center
                words.style = ObjectStyle(["scaling": .text(TextScaling.textDown.rawValue), "text_shadow_blur": .number(14), "text_shadow_distance": .number(4)])
                elements = [words]
            default:
                var bar = SlideObject(id: id + "-bar", text: "", x: 0.5, y: 0.86, z: -1, color: "#05080C", kind: .rectangle, width: 1, height: 0.17, opacity: 0.82)
                bar.animation = .slide
                var line = SlideObject(id: id + "-accent", text: "", x: 0.5, y: 0.775, color: accent, kind: .rectangle, width: 1, height: 0.01)
                line.animation = .fade
                elements = [bar, line, words]
            }
            var layout = PresentationTheme(id: id, name: args.string("name"), elements: elements)
            layout.galleryID = ShowGalleries.lowerThirds.id
            try state.session.storePresentationTheme(layout)
            if let outputID = args.optionalString("output_id"), !outputID.isEmpty {
                // Only the kinds that belong in a lower third use it; other slides keep the display's own design.
                let index = try state.session.outputIndex(outputID)
                var look = state.session.outputs[index].displayLook
                for kind in (args.raw["kinds"] as? [String]) ?? [ItemKind.song.rawValue, ItemKind.scripture.rawValue] {
                    guard ItemKind(rawValue: kind) != nil else { throw StudioError("Choose kinds from: " + ItemKind.allCases.map(\.rawValue).joined(separator: ", ") + ".") }
                    look.themeOverrides[kind] = id
                }
                look.wordsOnlyForSongs = true
                state.session.setLook(look, at: index)
            }
            return ["layout_id": id]
        },
        CommandDefinition("set_output_stage_layout", "Show a stage layout on a display instead of the audience picture, or go back to the audience picture with an empty layout_id. A Look can save the choice.",
                          [PresentationCommands.outputID, CommandField("layout_id", "string", "Layout from list_stage_layouts, or empty.")],
                          result: PresentationCommands.ack) { state, args in
            let index = try state.session.outputIndex(args.string("output_id"))
            let id = args.string("layout_id")
            if !id.isEmpty { _ = try state.session.presentationTheme(id) }
            var look = state.session.outputs[index].displayLook
            look.stageLayoutID = id.isEmpty ? nil : id
            state.session.setLook(look, at: index)
            return ["ok": true]
        }
    ]

    static let canvasCommands: [CommandDefinition] = [
        CommandDefinition("list_canvases", "List canvases: pictures spread across several displays, each display showing its slice.", [],
                          result: CommandField.structure([CommandField("canvases", "array", "Canvases.", items: ["type": "object"])]), readOnly: true) { state, _ in
            ["canvases": state.session.showSetup.canvases.map(\.record)]
        },
        CommandDefinition("create_canvas", "Spread media across several displays, such as three LED walls side by side. Without slices the displays are placed side by side in the order given.",
                          [CommandField("name", "string", "Canvas name."), CommandField("output_ids", "array", "Displays on the canvas, left to right.", items: ["type": "string"]),
                           CommandField("width", "integer", "Canvas width in pixels. Defaults to 1920 per display.", required: false, min: 320, max: 16_384),
                           CommandField("height", "integer", "Canvas height in pixels. Defaults to 1080.", required: false, min: 180, max: 16_384)],
                          result: CommandField.structure([CommandField("canvas_id", "string", "New canvas.")]), draftEdit: true) { state, args in
            let ids = args.strings("output_ids") ?? []
            for id in ids { _ = try state.session.outputIndex(id) }
            let width = args.integer("width", default: 1920 * max(1, ids.count)), height = args.integer("height", default: 1080)
            let canvas = OutputCanvas(name: args.string("name"), width: width, height: height, slices: OutputCanvas.sideBySide(ids, width: width, height: height))
            try canvas.validate()
            state.session.showSetup.canvases.append(canvas)
            for id in ids { state.session.showSetup.outputSettings[id, default: OutputSettings()].canvasID = canvas.id }
            return ["canvas_id": canvas.id]
        },
        CommandDefinition("update_canvas", "Change a canvas's name, size, spanning or each display's slice.",
                          [CommandField("canvas_id", "string", "Canvas from list_canvases."), CommandField("name", "string", "Name.", required: false),
                           CommandField("width", "integer", "Width in pixels.", required: false, min: 320, max: 16_384), CommandField("height", "integer", "Height in pixels.", required: false, min: 180, max: 16_384),
                           CommandField("spans", "boolean", "Play media across the whole canvas. Off, each display plays its own.", required: false),
                           CommandField("slices", "array", "Each display's slice in canvas pixels.", required: false, items: CommandField.structure([
                            CommandField("output_id", "string", "Display."), CommandField("x", "integer", "Left edge."), CommandField("y", "integer", "Top edge."),
                            CommandField("width", "integer", "Width."), CommandField("height", "integer", "Height.")]))],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.showSetup.canvases.index(of: args.string("canvas_id"), "Canvas")
            var canvas = state.session.showSetup.canvases[index]
            if let name = args.optionalString("name") { canvas.name = name }
            if let width = args.optionalNumber("width") { canvas.width = Int(width) }
            if let height = args.optionalNumber("height") { canvas.height = Int(height) }
            if let spans = args.optionalFlag("spans") { canvas.spans = spans }
            if let slices = args.raw["slices"] as? [JSONRecord] {
                canvas.slices = try slices.map { record in
                    let id = record["output_id"] as? String ?? ""
                    _ = try state.session.outputIndex(id)
                    func int(_ key: String) -> Int { (record[key] as? NSNumber)?.intValue ?? 0 }
                    return OutputCanvas.Slice(outputID: id, x: int("x"), y: int("y"), width: int("width"), height: int("height"))
                }
            }
            try canvas.validate()
            for key in state.session.showSetup.outputSettings.keys where state.session.showSetup.outputSettings[key]?.canvasID == canvas.id {
                state.session.showSetup.outputSettings[key]?.canvasID = nil
            }
            for slice in canvas.slices { state.session.showSetup.outputSettings[slice.outputID, default: OutputSettings()].canvasID = canvas.id }
            state.session.showSetup.canvases[index] = canvas
            return ["ok": true]
        },
        CommandDefinition("delete_canvas", "Delete a canvas. Its displays go back to showing their own media whole.", [CommandField("canvas_id", "string", "Canvas from list_canvases.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.showSetup.canvases.index(of: args.string("canvas_id"), "Canvas")
            let id = state.session.showSetup.canvases.remove(at: index).id
            for key in state.session.showSetup.outputSettings.keys where state.session.showSetup.outputSettings[key]?.canvasID == id {
                state.session.showSetup.outputSettings[key]?.canvasID = nil
            }
            return ["ok": true]
        }
    ]
}


/// Ready-made stage layouts, built from text boxes with live information and live fills.
enum StageStarters {
    static let designs = ["band", "speaker", "lyrics", "multiview"]

    static func layout(_ design: String, outputs: [String], timerID: String?) -> PresentationTheme {
        let id = UUID().uuidString
        var number = 0
        func box(_ link: LinkedText, x: Double, y: Double, width: Double, height: Double, size: Double, color: String = "#FFFFFF",
                 weight: SlideFontWeight = .semibold, align: SlideTextAlignment = .left) -> SlideObject {
            number += 1
            var object = SlideObject(id: id + "-\(number)", text: "", x: x, y: y, color: color, fontSize: size, width: width, height: height, alignment: align, weight: weight)
            var style = ObjectStyle(["linked_text": .text(link.rawValue), "scaling": .text(TextScaling.textDown.rawValue)])
            if link == .timer, let timerID { style.set("linked_timer_id", .text(timerID)) }
            object.style = style
            return object
        }
        func fill(_ kind: ObjectFillKind, x: Double, y: Double, width: Double, height: Double, output: String? = nil) -> SlideObject {
            number += 1
            var object = SlideObject(id: id + "-\(number)", text: "", x: x, y: y, kind: .rectangle, width: width, height: height)
            var style = ObjectStyle(["fill_style": .text(kind.rawValue), "corner_radius": .number(10)])
            if let output { style.set("fill_output_id", .text(output)) }
            object.style = style
            return object
        }
        var layout: PresentationTheme
        switch design {
        case "speaker":
            layout = PresentationTheme(id: id, name: "Speaker", elements: [
                box(.time, x: 0.2, y: 0.1, width: 0.36, height: 0.14, size: 96, weight: .bold),
                box(.timer, x: 0.8, y: 0.1, width: 0.36, height: 0.14, size: 96, color: "#FFD60A", weight: .bold, align: .right),
                box(.stageNotes, x: 0.5, y: 0.52, width: 0.94, height: 0.58, size: 64),
                box(.stageMessage, x: 0.5, y: 0.92, width: 0.94, height: 0.1, size: 54, color: "#FFD60A", weight: .bold, align: .center)
            ])
        case "lyrics":
            layout = PresentationTheme(id: id, name: "Lyrics", elements: [
                box(.currentText, x: 0.5, y: 0.36, width: 0.94, height: 0.56, size: 96, weight: .bold, align: .center),
                box(.nextText, x: 0.5, y: 0.8, width: 0.94, height: 0.22, size: 54, color: "#8E8E93", align: .center),
                box(.stageMessage, x: 0.5, y: 0.95, width: 0.94, height: 0.08, size: 44, color: "#FFD60A", weight: .bold, align: .center)
            ])
        case "multiview":
            let count = max(1, min(4, outputs.count))
            layout = PresentationTheme(id: id, name: "Multiview", elements: outputs.prefix(4).enumerated().map { index, output in
                let column = Double(index % 2), row = Double(index / 2)
                return fill(.screenPreview, x: 0.26 + column * 0.48, y: count <= 2 ? 0.5 : 0.27 + row * 0.47, width: 0.46, height: 0.44, output: output)
            } + [box(.time, x: 0.5, y: 0.96, width: 0.3, height: 0.06, size: 40, align: .center)])
        default:
            layout = PresentationTheme(id: id, name: "Band", elements: [
                fill(.currentSlide, x: 0.26, y: 0.3, width: 0.48, height: 0.48),
                fill(.nextSlide, x: 0.76, y: 0.3, width: 0.44, height: 0.44),
                box(.currentSection, x: 0.26, y: 0.6, width: 0.48, height: 0.07, size: 48, color: "#FF453A", weight: .bold),
                box(.nextSection, x: 0.76, y: 0.6, width: 0.44, height: 0.07, size: 40, color: "#8E8E93"),
                fill(.chordChart, x: 0.5, y: 0.82, width: 0.96, height: 0.28),
                box(.time, x: 0.88, y: 0.05, width: 0.22, height: 0.07, size: 40, align: .right),
                box(.songKey, x: 0.12, y: 0.05, width: 0.22, height: 0.07, size: 40, color: "#64D2FF")
            ])
        }
        layout.backgroundColor = "#000000"
        layout.backgroundOpacity = 1
        return layout
    }
}
