import Foundation

// Stage screens are the displays the band, singers or speaker see. Each shows a stage layout (a design of live
// information such as the current and next slide, song sections, notes and clocks) instead of the audience picture.
// The stage message is a private note to them that only stage screens show, kept apart from every audience layer:
// clearing layers leaves it up, and only Hide takes it down.

/// Stage settings a church keeps from week to week: the quick phrases the Stage tab offers for the stage message.
struct StageSetup: Codable, Equatable {
    var phrases = StageSetup.defaultPhrases

    static let defaultPhrases = ["Wrap it up", "Two minutes", "Five minutes", "Go to the chorus", "One more time", "Last chorus", "Slow down", "Watch me"]

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        phrases = (try? values.decodeIfPresent([String].self, forKey: .phrases)) ?? Self.defaultPhrases
    }
}

extension StudioSession {
    /// Displays showing a stage layout. They are the only displays that show the stage message.
    var stageScreenIndices: [Int] { outputs.indices.filter { outputs[$0].isStageScreen } }

    var stageLayouts: [PresentationTheme] { presentationThemes(in: ShowGalleries.stage.id) }

    /// The stage screens a stage message goes to: the one named, which must be a stage screen, or all of them.
    func stageScreenIndices(_ outputID: String?) throws -> [Int] {
        if let outputID, !outputID.isEmpty {
            let index = try outputIndex(outputID)
            guard outputs[index].isStageScreen else {
                throw StudioError("\(outputs[index].name) is an audience display. Make it a stage screen in Settings › Displays to send it stage messages.")
            }
            return [index]
        }
        let indices = stageScreenIndices
        guard !indices.isEmpty else { throw StudioError("No display is a stage screen yet. Make one a stage screen in Settings › Displays.") }
        return indices
    }

    /// A stage layout name not yet used, such as Band 2.
    func unusedStageLayoutName(_ base: String) -> String {
        let names = Set(stageLayouts.map(\.name))
        var name = base, number = 2
        while names.contains(name) { name = "\(base) \(number)"; number += 1 }
        return name
    }

    /// Makes a stage layout from a starting design, or a copy of another layout, and selects it for the designer.
    @discardableResult
    mutating func makeStageLayout(design: String, name: String?, copyOf copyID: String?, timerID: String?) throws -> PresentationTheme {
        ensureGallery(ShowGalleries.stage)
        var layout: PresentationTheme
        if design == "copy" {
            guard let copyID, !copyID.isEmpty else { throw StudioError("Choose the layout to copy with copy_layout_id.") }
            layout = try presentationTheme(copyID)
            layout.id = UUID().uuidString
            layout.name = unusedStageLayoutName(name.flatMap { $0.isEmpty ? nil : $0 } ?? "Copy of " + layout.name)
        } else {
            guard StageStarters.designs.contains(design) else { throw StudioError("Choose a design: " + StageStarters.designs.joined(separator: ", ") + ", or copy.") }
            layout = StageStarters.layout(design, outputs: outputs.map(\.id), timerID: timerID ?? showSetup.timers.first?.id)
            layout.name = unusedStageLayoutName(name.flatMap { $0.isEmpty ? nil : $0 } ?? StageStarters.title(design))
        }
        layout.galleryID = ShowGalleries.stage.id
        try storePresentationTheme(layout)
        selectThemeLayout(layout)
        return layout
    }

    /// Makes a display a stage screen showing a layout, or an audience display again with nil.
    mutating func setStageLayout(_ layoutID: String?, at index: Int) throws {
        if let layoutID {
            let layout = try presentationTheme(layoutID)
            guard layout.resolvedGalleryID == ShowGalleries.stage.id else { throw StudioError("Choose a layout from list_stage_layouts.") }
        }
        var look = outputs[index].displayLook
        look.stageLayoutID = layoutID
        setLook(look, at: index)
        if layoutID == nil { outputs[index].hideStageMessage() }
    }

    func stageScreenRecord(_ index: Int) -> JSONRecord {
        let output = outputs[index]
        var result: JSONRecord = ["output_id": output.id, "name": output.name, "role": output.isStageScreen ? "stage" : "audience"]
        if let id = output.look?.stageLayoutID {
            result["layout_id"] = id
            result["layout_name"] = stageLayouts.first { $0.id == id }?.name
        }
        result["stage_message"] = output.channels?.stage
        result["flash"] = output.channels?.stageFlash == true
        return result
    }
}

extension ShowCommands {
    private static let layoutID = CommandField("layout_id", "string", "Stage layout from list_stage_layouts.")

    static let stageCommands: [CommandDefinition] = [
        CommandDefinition("list_stage_layouts", "List stage layouts, the designs stage screens show, with the stage screens using each, and the starting designs create_stage_layout offers.", [],
                          result: CommandField.structure([CommandField("layouts", "array", "Stage layouts with the displays using each.", items: ["type": "object"]),
                                                          CommandField("designs", "array", "Starting designs for a new layout.", items: ["type": "object"])]), readOnly: true) { state, _ in
            ["layouts": state.session.stageLayouts.map { layout in
                ["layout_id": layout.id, "name": layout.name, "size": layout.canvasSize.record,
                 "output_ids": state.session.outputs.filter { $0.look?.stageLayoutID == layout.id }.map(\.id)]
             },
             "designs": StageStarters.designs.map { ["design": $0, "name": StageStarters.title($0), "summary": StageStarters.summary($0)] }]
        },
        CommandDefinition("list_stage_screens", "List every display with its role: stage (it shows a stage layout to the band or speaker, and the stage message) or audience, with each stage screen's layout and stage message, as the Stage tab shows them.", [],
                          result: CommandField.structure([CommandField("displays", "array", "Each display's role, layout and stage message.", items: ["type": "object"]),
                                                          CommandField("phrases", "array", "Quick phrases for the stage message.", items: ["type": "string"])]), readOnly: true) { state, _ in
            ["displays": state.session.outputs.indices.map(state.session.stageScreenRecord), "phrases": state.session.showSetup.stage.phrases]
        },
        CommandDefinition("create_stage_layout", "Make a stage layout and select it in the stage designer (open_stage_designer): from a starting design (band: the current and next slide, song sections, chords and the key; speaker: notes, the clock and a timer; lyrics: big current and next words; multiview: every display; basic: the current and next slide, the clock and the stage message; blank: an empty black layout), or a copy of another layout.",
                          [CommandField("design", "string", "Starting design, or copy.", choices: StageStarters.designs + ["copy"]),
                           CommandField("name", "string", "Layout name. Defaults to the design's name, numbered when it is taken.", required: false),
                           CommandField("copy_layout_id", "string", "With design copy: the layout to copy.", required: false),
                           CommandField("timer_id", "string", "Timer for the speaker design. Defaults to the first timer.", required: false)],
                          result: CommandField.structure([CommandField("layout_id", "string", "The new layout."), CommandField("name", "string", "Its name.")]), draftEdit: true) { state, args in
            let layout = try state.session.makeStageLayout(design: args.string("design"), name: args.optionalString("name"),
                                                           copyOf: args.optionalString("copy_layout_id"), timerID: args.optionalString("timer_id"))
            return ["layout_id": layout.id, "name": layout.name]
        },
        CommandDefinition("set_display_role", "Choose what a display is used for, as Settings › Displays' Used for does: audience, which shows the service, or stage, which shows a stage layout to the band or speaker and is the only kind of display that shows the stage message. A new stage screen gets the layout given, the first stage layout, or a new Band layout.",
                          [PresentationCommands.outputID, CommandField("role", "string", "What the display is used for.", choices: ["audience", "stage"]),
                           CommandField("layout_id", "string", "With stage: the layout to show.", required: false)],
                          result: CommandField.structure([CommandField("display", "object", "The display's role and layout.")])) { state, args in
            let index = try state.session.outputIndex(args.string("output_id"))
            if args.string("role") == "audience" {
                try state.session.setStageLayout(nil, at: index)
            } else {
                var id = args.optionalString("layout_id").flatMap { $0.isEmpty ? nil : $0 } ?? state.session.outputs[index].look?.stageLayoutID ?? state.session.stageLayouts.first?.id
                if id == nil { id = try state.session.makeStageLayout(design: "band", name: nil, copyOf: nil, timerID: nil).id }
                try state.session.setStageLayout(id, at: index)
            }
            return ["display": state.session.stageScreenRecord(index)]
        },
        CommandDefinition("set_output_stage_layout", "Choose the stage layout a stage screen shows, as the layout menu does in the Stage tab, on the Looks page, in Settings › Displays and on the display's card. An empty layout_id makes the display an audience display again. A Look can save the choice.",
                          [PresentationCommands.outputID, CommandField("layout_id", "string", "Layout from list_stage_layouts, or empty.")],
                          result: PresentationCommands.ack) { state, args in
            let index = try state.session.outputIndex(args.string("output_id"))
            let id = args.string("layout_id")
            try state.session.setStageLayout(id.isEmpty ? nil : id, at: index)
            return ["ok": true]
        },
        CommandDefinition("set_stage_layout_size", "Set the size a stage layout is laid out at, as the stage designer's Layout size menu does, so it fills a stage screen that is not 16:9, such as 1920 × 1200 or a portrait 1080 × 1920. Objects keep their places as fractions of the layout, and font sizes stay in pixels. list_stage_layout_sizes gives the usual sizes and each display's own.",
                          [CommandField("layout_id", "string", "Layout from list_stage_layouts."),
                           CommandField("width", "integer", "Width in pixels.", min: CanvasSize.range.lowerBound, max: CanvasSize.range.upperBound),
                           CommandField("height", "integer", "Height in pixels.", min: CanvasSize.range.lowerBound, max: CanvasSize.range.upperBound)],
                          result: CommandField.structure([CommandField("size", schema: CommandField.structure([
                            CommandField("width", "number", "Width in pixels."), CommandField("height", "number", "Height in pixels."),
                            CommandField("ratio", "string", "Its usual name, such as 16:10, or custom."), CommandField("title", "string", "As the menu shows it.")]))]),
                          draftEdit: true) { state, args in
            let id = args.string("layout_id")
            guard state.session.stageLayouts.contains(where: { $0.id == id }) else { throw StudioError("Choose a layout from list_stage_layouts.") }
            var layout = try state.session.presentationTheme(id)
            let size = CanvasSize(width: Double(args.integer("width", default: 1920)), height: Double(args.integer("height", default: 1080))).clamped()
            // Guides placed past the new edges come back inside it.
            layout.guides = layout.guides?.map { guide in
                var guide = guide
                guide.position = min(guide.position, guide.orientation == .vertical ? size.width : size.height)
                return guide
            }
            layout.canvas = size.isStandard ? nil : size
            try state.session.storePresentationTheme(layout)
            return ["size": size.record]
        },
        CommandDefinition("set_stage_message_phrases", "Set the quick phrases the Stage tab offers for the stage message, such as Wrap it up, in order. An empty list goes back to the standard phrases.",
                          [CommandField("phrases", "array", "Up to 16 short phrases.", items: ["type": "string"])],
                          result: CommandField.structure([CommandField("phrases", "array", "The phrases now offered.", items: ["type": "string"])]), draftEdit: true) { state, args in
            let phrases = (args.strings("phrases") ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard phrases.count <= 16, phrases.allSatisfy({ $0.count <= 60 }) else { throw StudioError("Give up to 16 phrases of up to 60 characters.") }
            state.session.showSetup.stage.phrases = phrases.isEmpty ? StageSetup.defaultPhrases : phrases
            return ["phrases": state.session.showSetup.stage.phrases]
        }
    ]
}

/// Ready-made stage layouts, built from text boxes with live information and live fills, on black.
enum StageStarters {
    static let designs = ["band", "speaker", "lyrics", "multiview", "basic", "blank"]

    static func title(_ design: String) -> String {
        design == "multiview" ? "Multiview" : design.prefix(1).uppercased() + design.dropFirst()
    }

    static func summary(_ design: String) -> String {
        switch design {
        case "band": "Current and next slide, song sections, chords and the key"
        case "speaker": "Notes, the clock and a timer"
        case "lyrics": "Big current and next words"
        case "multiview": "Every display at once"
        case "basic": "Current and next slide, the clock and the stage message"
        default: "An empty layout to build yourself"
        }
    }

    static func symbol(_ design: String) -> String {
        switch design {
        case "band": "guitars"
        case "speaker": "person.wave.2"
        case "lyrics": "text.alignleft"
        case "multiview": "rectangle.split.2x2"
        case "basic": "rectangle.split.2x1"
        default: "square.dashed"
        }
    }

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
        func caption(_ words: String, x: Double, y: Double, width: Double, color: String = "#8E8E93") -> SlideObject {
            number += 1
            return SlideObject(id: id + "-\(number)", text: words, x: x, y: y, color: color, fontSize: 30, width: width, height: 0.05, alignment: .left, weight: .bold)
        }
        func fill(_ kind: ObjectFillKind, x: Double, y: Double, width: Double, height: Double, output: String? = nil) -> SlideObject {
            number += 1
            var object = SlideObject(id: id + "-\(number)", text: "", x: x, y: y, kind: .rectangle, width: width, height: height)
            var style = ObjectStyle(["fill_style": .text(kind.rawValue), "corner_radius": .number(10)])
            if let output { style.set("fill_output_id", .text(output)) }
            object.style = style
            return object
        }
        let message = { (y: Double, size: Double) in box(.stageMessage, x: 0.5, y: y, width: 0.94, height: 0.1, size: size, color: "#FFD60A", weight: .bold, align: .center) }
        var layout: PresentationTheme
        switch design {
        case "speaker":
            layout = PresentationTheme(id: id, name: "Speaker", elements: [
                box(.time, x: 0.2, y: 0.1, width: 0.36, height: 0.14, size: 96, weight: .bold),
                box(.timer, x: 0.8, y: 0.1, width: 0.36, height: 0.14, size: 96, color: "#FFD60A", weight: .bold, align: .right),
                box(.stageNotes, x: 0.5, y: 0.52, width: 0.94, height: 0.58, size: 64),
                message(0.92, 54)
            ])
        case "lyrics":
            layout = PresentationTheme(id: id, name: "Lyrics", elements: [
                box(.currentText, x: 0.5, y: 0.36, width: 0.94, height: 0.56, size: 96, weight: .bold, align: .center),
                box(.nextText, x: 0.5, y: 0.8, width: 0.94, height: 0.22, size: 54, color: "#8E8E93", align: .center),
                message(0.95, 44)
            ])
        case "multiview":
            let count = max(1, min(4, outputs.count))
            layout = PresentationTheme(id: id, name: "Multiview", elements: outputs.prefix(4).enumerated().map { index, output in
                let column = Double(index % 2), row = Double(index / 2)
                return fill(.screenPreview, x: 0.26 + column * 0.48, y: count <= 2 ? 0.5 : 0.27 + row * 0.47, width: 0.46, height: 0.44, output: output)
            } + [box(.time, x: 0.5, y: 0.96, width: 0.3, height: 0.06, size: 40, align: .center)])
        case "basic":
            layout = PresentationTheme(id: id, name: "Basic", elements: [
                caption("NOW", x: 0.33, y: 0.1, width: 0.62),
                fill(.currentSlide, x: 0.33, y: 0.45, width: 0.62, height: 0.62),
                caption("NEXT", x: 0.82, y: 0.2, width: 0.32),
                fill(.nextSlide, x: 0.82, y: 0.4, width: 0.32, height: 0.32),
                box(.time, x: 0.82, y: 0.68, width: 0.32, height: 0.12, size: 80, weight: .bold, align: .right),
                message(0.88, 60)
            ])
        case "blank":
            layout = PresentationTheme(id: id, name: "Blank", elements: [])
        default:
            layout = PresentationTheme(id: id, name: "Band", elements: [
                fill(.currentSlide, x: 0.26, y: 0.3, width: 0.48, height: 0.48),
                fill(.nextSlide, x: 0.76, y: 0.3, width: 0.44, height: 0.44),
                box(.currentSection, x: 0.26, y: 0.6, width: 0.48, height: 0.07, size: 48, color: "#FF453A", weight: .bold),
                box(.nextSection, x: 0.76, y: 0.6, width: 0.44, height: 0.07, size: 40, color: "#8E8E93"),
                fill(.chordChart, x: 0.5, y: 0.82, width: 0.96, height: 0.28),
                box(.time, x: 0.88, y: 0.05, width: 0.22, height: 0.07, size: 40, align: .right),
                box(.songKey, x: 0.12, y: 0.05, width: 0.22, height: 0.07, size: 40, color: "#64D2FF"),
                box(.stageMessage, x: 0.5, y: 0.05, width: 0.5, height: 0.07, size: 40, color: "#FFD60A", weight: .bold, align: .center)
            ])
        }
        layout.backgroundColor = "#000000"
        layout.backgroundOpacity = 1
        return layout
    }
}
