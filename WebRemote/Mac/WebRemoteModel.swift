#if os(macOS)
import Foundation

@MainActor
final class WebRemoteModel {
    private weak var store: StudioStore?
    private let catalog = WebRemoteCatalog()
    private let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName

    init(store: StudioStore) {
        self.store = store
        store.registerNativeTool(name: "get_web_remote_state",
                                 description: "Read the presentations and slide IDs available in the web remote, the current service, and the cues marked Live and Up Next. Service IDs identify local plans. A library entry with no serviceId is a saved copy.",
                                 inputs: CommandField.structure([]), readOnly: true) { [self] _ in
            try stateRecord()
        }
        let take = Self.takeCommand
        store.registerNativeTool(name: take.name, description: take.description, inputs: CommandField.structure(take.inputs),
                                 outputSchema: take.result) { [weak store] args in
            guard let store else { throw StudioError("Open Screens to take a slide.") }
            return try store.perform(take, args)
        }
        store.registerNativeTool(name: "get_web_remote_thumbnail",
                                 description: "Read the same JPEG slide preview displayed in the web remote. Use the thumbnail path from get_web_remote_state.",
                                 inputs: CommandField.structure([CommandField("path", "string", "Thumbnail path from the web remote catalog.")]),
                                 outputSchema: CommandField.structure([CommandField("mime_type", "string", "Image format."), CommandField("base64", "string", "Base64-encoded JPEG.")]),
                                 readOnly: true) { [self] args in
            let data = try thumbnail(path: args["path"] as? String ?? "")
            return ["mime_type": "image/jpeg", "base64": data.base64EncodedString()]
        }
    }

    func stateData() throws -> Data {
        try JSONSerialization.data(withJSONObject: stateRecord())
    }

    func take(data: Data) throws -> Data {
        guard let store, let input = try JSONSerialization.jsonObject(with: data) as? JSONRecord,
              Set(input.keys).isSubset(of: ["itemId", "slideId", "serviceId"]),
              let item = input["itemId"] as? String, let slide = input["slideId"] as? String else {
            throw StudioError("Choose a presentation and slide from the remote.")
        }
        var args: JSONRecord = ["item_id": item, "slide_id": slide]
        if let service = input["serviceId"], !(service is NSNull) { args["service_id"] = service }
        try store.perform(Self.takeCommand.name, args)
        return try stateData()
    }

    func thumbnail(path: String) throws -> Data {
        guard let store else { throw StudioError("Open Screens to view slides.") }
        catalog.refresh(from: store)
        return try catalog.thumbnail(path)
    }

    func handle(_ request: WebRemoteRequest) -> WebRemoteResponse {
        do {
            switch (request.method, request.path) {
            case ("GET", "/api/state"):
                return WebRemoteResponse(body: try stateData())
            case ("POST", "/api/take"):
                return WebRemoteResponse(body: try take(data: request.body))
            case ("GET", let path) where path.hasPrefix("/api/thumbnail/"):
                return WebRemoteResponse(contentType: "image/jpeg", body: try thumbnail(path: path), cacheControl: "private, max-age=86400, immutable")
            default:
                return .error(404, "Remote operation not found.")
            }
        } catch {
            // Store errors can contain private local recovery paths. Only return cue validation and
            // ordinary availability messages to browsers; detailed disk errors stay on the Mac.
            if request.path.hasPrefix("/api/thumbnail/") { return .error(404, "This slide preview is unavailable.") }
            let message = (error as? StudioError)?.message ?? "Screens could not complete this request."
            return .error(409, message.contains("/") ? "Screens could not take this slide. Check the booth Mac." : message)
        }
    }

    private func stateRecord() throws -> JSONRecord {
        guard let store else { throw StudioError("Open Screens to view the service.") }
        catalog.refresh(from: store)
        var state: JSONRecord = ["host": hostName, "services": catalog.services, "library": catalog.library,
                                 "activeServiceId": store.service.id, "liveServiceId": NSNull(), "nextServiceId": NSNull(),
                                 "liveSlideId": NSNull(), "nextSlideId": NSNull(), "liveItemId": NSNull(), "nextItemId": NSNull()]
        guard let takeID = store.servicePlaybackTakeID else { return state }
        let followers = store.outputs.filter { $0.displayLook.followsService }
        let live = followers.lazy.compactMap { output -> LiveCue? in
            [output.channels?.announcement, output.visibleForeground, output.visibleMedia].compactMap { $0 }
                .first { $0.takeID == takeID }
        }.first
        guard let cue = live else { return state }
        state["liveSlideId"] = cue.slide.id
        state["liveItemId"] = cue.librarySourceID ?? cue.itemID
        let plan: ServicePlan?
        if let libraryID = cue.librarySourceID {
            plan = store.savedPresentations.first { $0.id == libraryID }?.playbackPlan
        } else {
            state["liveServiceId"] = cue.serviceID
            plan = store.scheduledServices.first { $0.id == cue.serviceID }
        }
        guard let plan else { return state }
        let sequence = plan.items.flatMap { item in item.slides.map { (item: item.id, slide: $0.id) } }
        var timed: String?
        for output in followers {
            if output.channels?.announcement?.takeID == takeID {
                timed = store.nextTimedSlideID(outputID: output.id, channel: .announcement)
            } else if output.live?.takeID == takeID {
                timed = store.nextTimedSlideID(outputID: output.id)
            }
            if timed != nil { break }
        }
        let next = timed.flatMap { id in sequence.first { $0.slide == id } } ?? sequence
            .firstIndex(where: { $0.item == cue.itemID && $0.slide == cue.slide.id })
            .flatMap { sequence.dropFirst($0 + 1).first }
        if let next {
            state["nextItemId"] = cue.librarySourceID ?? next.item
            state["nextSlideId"] = next.slide
            state["nextServiceId"] = state["liveServiceId"]
        }
        return state
    }

    private static let takeCommand = CommandDefinition(
        "take_web_remote_slide",
        "Take the identified slide on every following display. Provide a service and presentation from get_web_remote_state, or omit service_id and use a saved library entry ID. Opening a different service and taking its slide succeed together. Taking a saved copy leaves the service order intact.",
        [CommandField("service_id", "string", "Service ID from the remote catalog. Omit for a saved library copy.", required: false),
         CommandField("item_id", "string", "Presentation ID in the selected service or saved library."),
         CommandField("slide_id", "string", "Slide ID within that presentation.")],
        result: PresentationCommands.ack
    ) { state, args in
        let itemID = args.string("item_id"), slideID = args.string("slide_id")
        if let serviceID = args.raw["service_id"] as? String {
            guard let plan = state.session.scheduledServices.first(where: { $0.id == serviceID }),
                  let item = plan.items.first(where: { $0.id == itemID }), item.slides.contains(where: { $0.id == slideID }) else {
                throw StudioError("This service slide has changed. Choose it again from the drawer.")
            }
            if plan.id != state.session.service.id {
                state.session.openService(plan)
                state.undo.removeAll()
                state.redo.removeAll()
            }
            _ = try state.session.takeServiceSlide(slideID)
        } else {
            guard let entry = state.session.savedPresentations?.first(where: { $0.id == itemID }),
                  entry.item.slides.contains(where: { $0.id == slideID }) else {
                throw StudioError("This library slide has changed. Choose it again from the drawer.")
            }
            // Resolve transitions, artwork, announcement routing, and Looks against the saved
            // copy without inserting it into the service or replacing the booth's working draft.
            var playback = state.session
            playback.service = entry.playbackPlan
            _ = try playback.takeServiceSlide(slideID, librarySourceID: entry.id)
            state.session.outputs = playback.outputs
            state.session.servicePlayback = playback.servicePlayback
        }
        return ["ok": true]
    }
}
#endif
