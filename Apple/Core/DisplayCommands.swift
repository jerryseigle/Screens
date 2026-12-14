import Foundation

extension PresentationCommands {
    static let outputCommands: [CommandDefinition] = [
        CommandDefinition("select_output", "Choose the target display for the operator controls. Keeps its content unchanged.",
                          [outputID], result: CommandField.structure([outputID])) { state, args in
            let id = args.string("output_id")
            _ = try state.session.outputIndex(id)
            state.session.selectedOutputID = id
            return ["output_id": id]
        },
        CommandDefinition("add_output", "Create a named logical output with a blank feed and select it. In a cloud workspace it belongs to the Mac being run, and shows only in that Mac's Display panel.", [
            CommandField("name", "string", "Name shown in the Display panel."),
            CommandField("computer_id", "string", "The Mac it belongs to, from list_screens. Left out, the one chosen at the top of the Display panel.", required: false)
        ], result: CommandField.structure([outputID])) { state, args in
            let name = args.string("name")
            try StudioValidation.name(name, "Display name")
            let computer = args.string("computer_id")
            guard !computer.contains("/") else { throw StudioError("Use a computer ID from list_screens.") }
            var output = StudioOutput(name: name, live: nil)
            output.computer = computer.isEmpty ? nil : computer
            state.session.outputs.append(output)
            state.session.selectedOutputID = output.id
            return ["output_id": output.id]
        },
        CommandDefinition("rename_output", "Change the name of a configured display. Its ID and live content stay the same.", [
            outputID, CommandField("name", "string", "New name shown in the Display panel.")
        ], result: ack) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            let name = args.string("name")
            try StudioValidation.name(name, "Display name")
            state.session.outputs[i].name = name
            return ["ok": true]
        },
        CommandDefinition("move_output", "Change a display's place in the order displays are listed and numbered, in the Display panel and Settings › Displays, as dragging its handle there does. What each display shows stays the same.", [
            outputID, CommandField("to_index", "integer", "Its new zero-based place among every configured display, in the order list_outputs gives them.", min: 0)
        ], result: ack) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            let to = args.integer("to_index", default: i)
            guard state.session.outputs.indices.contains(to) else { throw StudioError("Choose a place from 0 to \(state.session.outputs.count - 1).") }
            state.session.outputs.insert(state.session.outputs.remove(at: i), at: to)
            return ["ok": true]
        },
        CommandDefinition("set_output_screen", "Choose the screen this output goes to, from list_screens. The computer that display is connected to puts the output on it when Screens opens or the display connects, even when the choice was made from home. Omit screen_id to clear the choice: it still belongs to that Mac, or to computer_id.", [
            outputID, CommandField("screen_id", "string", "A screen ID from list_screens, written as computer ID / display key.", required: false),
            CommandField("computer_id", "string", "With no screen_id: the Mac whose Display panel shows it, from list_screens, or every_mac.", required: false)
        ], result: ack) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            let display = args.string("screen_id").trimmingCharacters(in: .whitespaces)
            guard display.isEmpty || display.split(separator: "/").count == 2 else {
                throw StudioError("Use a screen ID from list_screens.")
            }
            let computer = args.string("computer_id")
            guard display.isEmpty || computer.isEmpty else { throw StudioError("Give a screen or a computer, not both.") }
            guard !computer.contains("/") else { throw StudioError("Use a computer ID from list_screens, or every_mac.") }
            // It stays with the Mac of the screen it had, unless another is named.
            let owner = computer.isEmpty ? (display.isEmpty ? state.session.outputs[i].assignedScreen : display)?.split(separator: "/").first.map(String.init)
                ?? state.session.outputs[i].computer : computer
            state.session.outputs[i].assignedScreen = display.isEmpty ? nil : display
            state.session.outputs[i].computer = owner == "every_mac" ? nil : owner
            return ["ok": true]
        },
        CommandDefinition("remove_output", "Remove a configured output and its live feed. At least one output must remain.",
                          [outputID], result: ack) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            guard state.session.outputs.count > 1 else { throw StudioError("Keep at least one display configured.") }
            state.session.removeLookSettings(for: state.session.outputs[i].id)
            state.session.outputs.remove(at: i)
            state.session.repairSelection()
            return ["ok": true]
        },
        CommandDefinition("show_slide", "Take this slide on one display using its designated layer. Announcements preserve the primary slide and Media. A primary slide changes Media only when assigned. For an explicit layer use show_output_slide_channel.",
                          [outputID, slideID, background], result: wrap("output", outputSchema)) { state, args in
            let i = try state.session.take(slideID: args.string("slide_id"), outputID: args.string("output_id"),
                                           backgroundOnly: args.flag("background_only"))
            return ["output": try state.session.outputRecord(i)]
        },
        CommandDefinition("route_outputs", "Apply multiple slide assignments together. For example, show scripture on one display and its background on another. All assignments are validated before any display changes.", [
            CommandField("assignments", "array", "One assignment for each target display.", items: CommandField.structure([outputID, slideID, background]))
        ], result: CommandField.structure([CommandField("outputs", "array", "Updated outputs.", items: outputSchema)])) { state, args in
            guard let assignments = args.raw["assignments"] as? [JSONRecord], !assignments.isEmpty else {
                throw StudioError("Provide at least one display assignment.")
            }
            var targets = Set<String>()
            var results: [JSONRecord] = []
            for assignment in assignments {
                let values = CommandValues(raw: assignment)
                let target = values.string("output_id")
                guard targets.insert(target).inserted else { throw StudioError("Each display needs exactly one assignment.") }
                let i = try state.session.take(slideID: values.string("slide_id"), outputID: target,
                                               backgroundOnly: values.flag("background_only"))
                results.append(try state.session.outputRecord(i))
            }
            return ["outputs": results]
        },
        CommandDefinition("clear_output", "Immediately clear one display to black, as Clear All does. The draft and other outputs stay unchanged, and a stage message stays up until hide_stage_message.",
                          [outputID], result: wrap("output", outputSchema)) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            state.session.outputs[i].clearEveryLayer()
            state.session.live.testPatterns[state.session.outputs[i].id] = nil
            return ["output": try state.session.outputRecord(i)]
        },
        stepCommand("next_slide", step: 1),
        stepCommand("previous_slide", step: -1)
    ] + channelCommands + displayLookCommands + servicePlaybackCommands

    private static func stepCommand(_ name: String, step: Int) -> CommandDefinition {
        let direction = step > 0 ? "next" : "previous"
        return CommandDefinition(name, "Take the \(direction) slide in service order on one output. If that display is blank, take the selected slide. Retains background-only playback.",
                                 [outputID], result: wrap("output", outputSchema)) { state, args in
            let id = args.string("output_id")
            let i = try state.session.outputIndex(id)
            let live = state.session.outputs[i].live
            let output = state.session.outputs[i]
            let ordered = state.session.service.items.flatMap(\.slides)
            // Pass over disabled slides, and stage-only slides on a display that is not a stage screen.
            let skips: (StudioSlide) -> Bool = { $0.isDisabled || !$0.goes(to: output) }
            let target: String
            if let current = output.playbackSlideID(in: state.session.service),
               let currentIndex = ordered.firstIndex(where: { $0.id == current }) {
                var index = currentIndex + step
                while ordered.indices.contains(index), skips(ordered[index]) { index += step }
                guard ordered.indices.contains(index) else { throw StudioError("There is no \(direction) slide in this service.") }
                target = ordered[index].id
            } else if let selected = state.session.selectedSlideID { target = selected }
            else if let first = ordered.first(where: { !skips($0) }) { target = first.id }
            else { throw StudioError("Add a slide before presenting.") }
            let mediaOnly = state.session.outputs[i].announcementPlayback == nil && live?.backgroundOnly == true && live?.restoreTextOnStep != true
            _ = try state.session.take(slideID: target, outputID: id, backgroundOnly: mediaOnly)
            return ["output": try state.session.outputRecord(i)]
        }
    }
}

extension StudioSession {
    @discardableResult
    mutating func take(slideID: String, outputID: String, backgroundOnly: Bool, forceSlide: Bool = false) throws -> Int {
        let i = try outputIndex(outputID)
        let p = try slideLocation(slideID)
        let item = service.items[p.item]
        let slide = item.slides[p.slide]
        try requirePlayable(slide)
        var cue = snapshot(item: item, slide: slide, backgroundOnly: backgroundOnly)
        if forceSlide { cue.hasExplicitDestination = true }
        outputs[i].take(cue, asAnnouncement: !forceSlide && !backgroundOnly && item.playsAsAnnouncement(slide))
        selectedItemID = item.id
        selectedSlideID = slideID
        selectedOutputID = outputID
        return i
    }
}

extension StudioOutput {
    mutating func take(_ cue: LiveCue, asAnnouncement: Bool = false) {
        if asAnnouncement, let serviceID = cue.serviceID {
            takeAnnouncement(cue)
            announcementPlayback = ServicePlaybackPosition(serviceID: serviceID, slideID: cue.slide.id, takeID: cue.takeID)
        } else {
            announcementPlayback = nil
            live = cue
            if cue.slide.hasAssignedMedia { playMedia(cue, sourceSlideID: cue.slide.id) }
        }
    }
}
