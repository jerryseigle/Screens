import Foundation

enum SlideTiming {
    static let minimum = 0.1
    static let maximum = 3600.0

    static func validate(_ seconds: Double) throws {
        guard (minimum...maximum).contains(seconds) else {
            throw StudioError("Choose a hold time between 0.1 and 3,600 seconds.")
        }
    }

    static func hold(from args: CommandValues) throws -> Double? {
        let seconds = args.number("seconds", default: 0)
        if seconds == 0 { return nil }
        try validate(seconds)
        return seconds
    }
}

extension PresentationCommands {
    private static func holdSeconds(required: Bool = true) -> CommandField {
        CommandField("seconds", "number", "Time in seconds from taking this slide to the next cue. Use 0 for manual advance or 0.1 through 3600 for timed playback.", required: required, min: 0, max: SlideTiming.maximum)
    }
    private static let loopField = CommandField("loop", "boolean", "When the last timed slide finishes, return to the first slide on this channel in the same presentation.")
    private static let slideHoldResult = CommandField.structure([slideID, holdSeconds()])
    private static let presentationHoldResult = CommandField.structure([
        itemID, loopField, CommandField("slides", "array", "Individual hold times, in presentation order.", items: slideHoldResult)
    ])

    private static func slideHold(_ slide: StudioSlide) -> JSONRecord {
        ["slide_id": slide.id, "seconds": slide.autoAdvanceSeconds ?? 0]
    }
    private static func presentationHold(_ item: ServiceItem) -> JSONRecord {
        ["item_id": item.id, "loop": item.loopsSlides, "slides": item.slides.map(slideHold)]
    }

    static let slideTimingCommands: [CommandDefinition] = [
        CommandDefinition("get_output_auto_advance", "Read the pending automatic cue on one output's slide or announcement channel. Manual playback and a timed last slide with looping off have no pending cue.", [
            outputID, CommandField("channel", "string", "Playback channel.", choices: ["slide", "announcement"])
        ], result: CommandField.structure([
            CommandField("running", "boolean", "An automatic cue is pending."),
            CommandField("next_slide_id", "string", "Upcoming slide ID.", required: false),
            CommandField("seconds", "number", "Configured hold time of the current slide.", required: false)
        ]), readOnly: true) { state, args in
            let id = args.string("output_id")
            _ = try state.session.outputIndex(id)
            let channel: LiveChannel = args.string("channel") == "announcement" ? .announcement : .slide
            guard let plan = state.session.timedSlidePlan(outputID: id, channel: channel) else { return ["running": false] }
            return ["running": true, "next_slide_id": state.session.service.items[plan.itemIndex].slides[plan.nextIndex].id, "seconds": plan.seconds]
        },
        CommandDefinition("get_slide_auto_advance", "Read the hold time of one slide. Zero means it waits for the operator.", [slideID], result: slideHoldResult, readOnly: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            return slideHold(state.session.service.items[location.item].slides[location.slide])
        },
        CommandDefinition("set_slide_auto_advance", "Set how long one slide stays on screen before advancing. Changing a live slide's hold restarts its timer. Zero cancels automatic advance.", [slideID, holdSeconds()], result: slideHoldResult, draftEdit: true) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            state.session.service.items[location.item].slides[location.slide].autoAdvanceSeconds = try SlideTiming.hold(from: args)
            return slideHold(state.session.service.items[location.item].slides[location.slide])
        },
        CommandDefinition("get_presentation_auto_advance", "Read looping and each slide's hold time for one presentation.", [itemID], result: presentationHoldResult, readOnly: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            return presentationHold(state.session.service.items[index])
        },
        CommandDefinition("set_presentation_auto_advance", "Set a hold for all current slides, change looping, or do both. Omit seconds to preserve individual hold times. Playback stays within this presentation.", [
            itemID, holdSeconds(required: false), CommandField("loop", schema: loopField.schema, required: false)
        ], result: presentationHoldResult, draftEdit: true) { state, args in
            let index = try state.session.itemIndex(args.string("item_id"))
            guard args.raw["seconds"] != nil || args.raw["loop"] != nil else {
                throw StudioError("Supply a hold time, a loop setting, or both.")
            }
            if args.raw["seconds"] != nil {
                let hold = try SlideTiming.hold(from: args)
                for i in state.session.service.items[index].slides.indices {
                    state.session.service.items[index].slides[i].autoAdvanceSeconds = hold
                }
            }
            if let loop = args.raw["loop"] as? Bool { state.session.service.items[index].loopsSlides = loop }
            return presentationHold(state.session.service.items[index])
        }
    ]
}
