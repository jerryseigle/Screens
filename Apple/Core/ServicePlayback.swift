import Foundation

struct ServicePlaybackPosition: Codable, Equatable {
    let serviceID: String
    let slideID: String
    var takeID: String? = nil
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

    mutating func takeServiceSlide(_ slideID: String, forceSlide: Bool = false, librarySourceID: String? = nil) throws -> JSONRecord {
        let followers = try followingOutputIndices()
        let location = try slideLocation(slideID)
        let item = service.items[location.item]
        let slide = item.slides[location.slide]
        var cue = snapshot(item: item, slide: slide, backgroundOnly: false)
        cue.librarySourceID = librarySourceID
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
        if action == "next_item" || action == "restart_item" {
            let current = reference.flatMap { try? slideLocation($0).item }
                ?? service.items.firstIndex { $0.id == selectedItemID }
            guard let current else { throw StudioError("Select a presentation with slides first.") }
            let target: ServiceItem?
            if action == "next_item" { target = service.items.dropFirst(current + 1).first { !$0.slides.isEmpty } }
            else { target = service.items[current] }
            guard let slide = target?.slides.first else { throw StudioError("There is no slide for this service action.") }
            return slide.id
        }
        let slides = service.items.flatMap(\.slides)
        guard let position, let i = slides.firstIndex(where: { $0.id == position }) else {
            guard let slideID = selectedSlideID ?? slides.first?.id else { throw StudioError("Add a slide before presenting.") }
            return slideID
        }
        let step = action == "next_slide" ? 1 : -1
        guard slides.indices.contains(i + step) else { throw StudioError("The service has no slide in that direction.") }
        return slides[i + step].id
    }
}

extension PresentationCommands {
    private static let followerIDs = CommandField("output_ids", "array", "IDs of the configured displays following service playback.", items: ["type": "string"])
    private static let serviceTakeResult = CommandField.structure([slideID, followerIDs])
    static let servicePlaybackCommands: [CommandDefinition] = [
        CommandDefinition("take_service_slide", "Take a service slide together on every following display. Each display uses its own Look. Preserves independent displays and the operator’s selected display.",
                          [slideID], result: serviceTakeResult) { state, args in
            try state.session.takeServiceSlide(args.string("slide_id"))
        },
        CommandDefinition("step_service_playback", "Navigate from the shared live service cue, even if the selected display has received a direct send. Move all following displays in a single action.",
                          [CommandField("action", "string", "Service transport action.", choices: ["next_slide", "previous_slide", "next_item", "restart_item"])],
                          result: serviceTakeResult) { state, args in
            let slideID = try state.session.nextServiceSlide(for: args.string("action"))
            return try state.session.takeServiceSlide(slideID)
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
