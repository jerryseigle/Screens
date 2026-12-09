import Foundation

struct ServicePlaybackPosition: Codable, Equatable {
    let serviceID: String
    let slideID: String
    var takeID: String? = nil
    /// Which time the slide comes in its song's arrangement, when sections repeat.
    var occurrence: Int? = nil
}

extension StudioSession {
    var currentServicePlaybackSlideID: String? {
        guard let position = servicePlayback, position.serviceID == service.id,
              (try? slideLocation(position.slideID)) != nil else { return nil }
        return position.slideID
    }

    private var serviceFollowerIndices: [Int] {
        outputs.indices.filter { outputs[$0].displayLook.followsService }
    }

    var serviceFollowerIDs: [String] { serviceFollowerIndices.map { outputs[$0].id } }

    func followingOutputIndices() throws -> [Int] {
        let followers = serviceFollowerIndices
        guard !followers.isEmpty else { throw StudioError("No displays follow the service. Choose a display for a direct send, or turn on Follow service.") }
        return followers
    }

    mutating func takeServiceSlide(_ slideID: String, forceSlide: Bool = false) throws -> JSONRecord {
        let followers = try followingOutputIndices()
        let location = try slideLocation(slideID)
        let item = service.items[location.item]
        let slide = item.slides[location.slide]
        var cue = snapshot(item: item, slide: slide, backgroundOnly: false)
        cue.followsServiceTiming = true
        if forceSlide { cue.hasExplicitDestination = true }
        let asAnnouncement = !forceSlide && item.playsAsAnnouncement(slide)
        for index in followers { outputs[index].take(cue, asAnnouncement: asAnnouncement) }
        servicePlayback = ServicePlaybackPosition(serviceID: service.id, slideID: slideID, takeID: cue.takeID)
        selectedItemID = item.id
        selectedSlideID = slideID
        return ["slide_id": slideID, "output_ids": followers.map { outputs[$0].id }]
    }

    func nextServiceSlide(for action: String) throws -> String {
        let position = currentServicePlaybackSlideID
        let reference = position ?? selectedSlideID
        if action == "next_item" || action == "previous_item" || action == "restart_item" {
            let current = reference.flatMap { try? slideLocation($0).item }
                ?? service.items.firstIndex { $0.id == selectedItemID }
            guard let current else { throw StudioError("Select a presentation with slides first.") }
            let target: ServiceItem?
            if action == "next_item" { target = service.items.dropFirst(current + 1).first { !$0.slides.isEmpty } }
            else if action == "previous_item" { target = service.items.prefix(current).last { !$0.slides.isEmpty } }
            else { target = service.items[current] }
            guard let slide = target?.slides.first else { throw StudioError("There is no slide for this service action.") }
            return slide.id
        }
        // Songs play in their chosen arrangement, so a repeated chorus comes back in its place.
        let order = servicePlayOrder
        let occurrence = servicePlayback?.occurrence ?? 1
        guard let position, let i = order.firstIndex(where: { $0.slideID == position && $0.occurrence == occurrence })
                ?? order.firstIndex(where: { $0.slideID == position }) else {
            // A live slide outside the chosen arrangement (a section called on purpose) steps through the master.
            let written = service.items.flatMap { $0.slides.map(\.id) }
            if let position, let w = written.firstIndex(of: position) {
                let target = w + (action == "next_slide" ? 1 : -1)
                guard written.indices.contains(target) else { throw StudioError("The service has no slide in that direction.") }
                return written[target]
            }
            guard let slideID = selectedSlideID ?? order.first?.slideID else { throw StudioError("Add a slide before presenting.") }
            return slideID
        }
        let step = action == "next_slide" ? 1 : -1
        guard order.indices.contains(i + step) else { throw StudioError("The service has no slide in that direction.") }
        return order[i + step].slideID
    }

    /// The occurrence the next step lands on, so the position follows the arrangement.
    func nextServiceOccurrence(for action: String) -> Int? {
        guard action == "next_slide" || action == "previous_slide", let position = currentServicePlaybackSlideID else { return nil }
        let order = servicePlayOrder
        let occurrence = servicePlayback?.occurrence ?? 1
        guard let i = order.firstIndex(where: { $0.slideID == position && $0.occurrence == occurrence }) ?? order.firstIndex(where: { $0.slideID == position }) else { return 1 }
        let target = i + (action == "next_slide" ? 1 : -1)
        return order.indices.contains(target) ? order[target].occurrence : nil
    }
}

extension PresentationCommands {
    private static let followerIDs = CommandField("output_ids", "array", "IDs of the configured displays following service playback.", items: ["type": "string"])
    private static let serviceTakeResult = CommandField.structure([slideID, followerIDs])
    static let servicePlaybackCommands: [CommandDefinition] = [
        CommandDefinition("take_service_slide", "Take a service slide together on every following display. Each display uses its own Look. Preserves independent displays and the operator’s selected display. When the song's arrangement repeats a section, occurrence says which time, as clicking that copy in the slide grid does, so Next carries on from there.",
                          [slideID, CommandField("occurrence", "integer", "Which time the slide comes in its song's arrangement, such as 2 for the second chorus. Defaults to the first.", required: false, min: 1)],
                          result: serviceTakeResult) { state, args in
            let slideID = args.string("slide_id")
            let occurrence = args.integer("occurrence", default: 1)
            if occurrence > 1 {
                let location = try state.session.slideLocation(slideID)
                let times = state.session.service.items[location.item].playOrder.filter { $0.slideIndex == location.slide }.count
                guard occurrence <= times else { throw StudioError("That slide comes \(times == 1 ? "once" : "\(times) times") in this arrangement.") }
            }
            let result = try state.session.takeServiceSlide(slideID)
            state.session.servicePlayback?.occurrence = occurrence
            return result
        },
        CommandDefinition("step_service_playback", "Navigate from the shared live service cue, even if the selected display has received a direct send. Move all following displays in a single action.",
                          [CommandField("action", "string", "Service transport action.", choices: ["next_slide", "previous_slide", "next_item", "previous_item", "restart_item"])],
                          result: serviceTakeResult) { state, args in
            let action = args.string("action")
            // Next first reveals the live slide's remaining builds, and Previous takes them back.
            if action == "next_slide", state.session.liveSlideHasPendingBuild, let slideID = state.session.currentServicePlaybackSlideID {
                _ = state.session.stepBuild(forward: true)
                return ["slide_id": slideID, "output_ids": state.session.serviceFollowerIDs]
            }
            if action == "previous_slide", state.session.liveSlideHasShownBuild, let slideID = state.session.currentServicePlaybackSlideID {
                _ = state.session.stepBuild(forward: false)
                return ["slide_id": slideID, "output_ids": state.session.serviceFollowerIDs]
            }
            let occurrence = state.session.nextServiceOccurrence(for: action)
            let slideID = try state.session.nextServiceSlide(for: action)
            let result = try state.session.takeServiceSlide(slideID)
            state.session.servicePlayback?.occurrence = occurrence
            return result
        },
        CommandDefinition("play_service_media", "Play one library item or built-in Media design on every following display. Displays with Media hidden keep it available behind their Look. Keeps the current slide, service position and target display.",
                          [CommandField("media_id", "string", "Asset from list_media. Supply exactly one of media_id or theme.", required: false), theme()],
                          result: CommandField.structure([followerIDs])) { state, args in
            let indices = try state.session.followingOutputIndices()
            let cue = try state.session.mediaCue(assetID: args.raw["media_id"] as? String, theme: SlideTheme(rawValue: args.string("theme")))
            for i in indices { state.session.outputs[i].playMedia(cue, sourceSlideID: nil) }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("get_service_playback", "Read the shared service position and which displays will receive its next cue. Direct sends have their own playback position.",
                          [], result: CommandField.structure([
                            CommandField("slide_id", "string", "Current shared slide in the open service.", required: false), followerIDs
                          ]), readOnly: true) { state, _ in
            var record: JSONRecord = ["output_ids": state.session.serviceFollowerIDs]
            record["slide_id"] = state.session.currentServicePlaybackSlideID
            return record
        }
    ]
}
