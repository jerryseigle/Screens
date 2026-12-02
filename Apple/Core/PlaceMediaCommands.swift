import Foundation

extension PresentationCommands {
    static let placementFields = [
        CommandField("media_id", "string", "Existing library asset ID.", required: false),
        CommandField("theme", "string", "Built-in background.", required: false, choices: SlideTheme.allCases.map(\.rawValue)),
        CommandField("name", "string", "File name for a new asset.", required: false),
        CommandField("mime_type", "string", "File type for a new asset.", required: false, choices: MediaAsset.supportedMIMEs),
        CommandField("data", "string", "Base64 image or movie file.", required: false),
        CommandField("path", "string", "Full path of a video on this Mac to play from where it is, at any size, instead of sending its bytes.", required: false)
    ]

    static let placementCommands: [CommandDefinition] = [
        CommandDefinition("place_media", "Assign media to a draft slide, insert or append new media slides, insert an image or video object, or import into the library. A batch is one undoable edit.", [
            CommandField("target", "string", "Destination.", choices: ["background", "image_object", "video_object", "append", "library"]),
            CommandField("item_id", "string", "Presentation for new slides.", required: false),
            CommandField("before_slide_id", "string", "With target append, insert before this slide in the presentation. Omit to add at the end.", required: false),
            CommandField("slide_id", "string", "Slide to update.", required: false),
            CommandField("assets", "array", "Ordered media references or files. Supply one for a background or image object.", items: CommandField.structure(placementFields))
        ], result: CommandField.structure([
            CommandField("slide_ids", "array", "Affected slide IDs.", items: ["type":"string"]),
            CommandField("object_id", "string", "New editable object when target is image_object or video_object.", required: false),
            CommandField("media_ids", "array", "Library media IDs in input order. Built-in themes have no media ID.", required: false, items: ["type":"string"])
        ]), draftEdit: true) { state, args in
            let target = args.string("target")
            guard let records = args.raw["assets"] as? [JSONRecord], !records.isEmpty, records.count <= 100,
                  !["background", "image_object", "video_object"].contains(target) || records.count == 1 else { throw StudioError("Choose one asset for an existing slide, or create new slides for several assets.") }
            var ids: [String] = []
            var mediaIDs: [String] = []
            var result: JSONRecord = [:]
            let parent = target == "append" ? try state.session.itemIndex(args.string("item_id")) : nil
            let existing = target == "background" ? try state.session.slideLocation(args.string("slide_id")) : nil
            var insertion = parent.map { state.session.service.items[$0].slides.count } ?? 0
            if let anchor = args.raw["before_slide_id"] as? String {
                guard let parent else { throw StudioError("Choose a presentation when inserting new slides.") }
                guard let index = state.session.service.items[parent].slides.firstIndex(where: { $0.id == anchor }) else {
                    throw StudioError("The destination slide is no longer in that presentation.")
                }
                insertion = index
            }
            for record in records {
                let placement = try state.session.service.resolvePlacement(record)
                if let mediaID = placement.mediaID { mediaIDs.append(mediaID) }
                if target == "image_object" || target == "video_object" {
                    let video = target == "video_object"
                    guard let id = placement.mediaID, state.session.service.media.contains(where: { $0.id == id && $0.isMovie == video }),
                          let insert = PresentationCommands.named["insert_slide_object"] else { throw StudioError(video ? "Choose a video to place on the slide." : "Choose an image to place on the slide.") }
                    let slideID = args.string("slide_id")
                    result = try insert.handle(&state, insert.validate(["slide_id": slideID, "kind": video ? "video" : "image", "media_id": id]))
                    ids.append(slideID)
                } else if let parent {
                    let slide = StudioSlide(label: placement.name, theme: placement.theme ?? .ink, objects: [], backgroundMediaID: placement.mediaID)
                    state.session.service.items[parent].slides.insert(slide, at: insertion)
                    insertion += 1
                    state.session.selectedItemID = state.session.service.items[parent].id
                    state.session.selectedSlideID = slide.id
                    ids.append(slide.id)
                } else if let existing {
                    var slide = state.session.service.items[existing.item].slides[existing.slide]
                    if let theme = placement.theme { slide.theme = theme }
                    slide.backgroundMediaID = placement.mediaID
                    slide.triggersTheme = placement.theme != nil
                    state.session.service.items[existing.item].slides[existing.slide] = slide
                    ids.append(slide.id)
                }
            }
            result["slide_ids"] = ids
            result["media_ids"] = mediaIDs
            return result
        },
        CommandDefinition("relocate_slide", "Move a slide within or across presentations. The optional anchor is the slide it should precede.", [
            slideID, itemID, CommandField("before_slide_id", "string", "Insert before this slide, or omit to append.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            let from = try state.session.slideLocation(args.string("slide_id"))
            let to = try state.session.itemIndex(args.string("item_id"))
            let anchor = args.raw["before_slide_id"] as? String
            if anchor == args.string("slide_id"), from.item == to { return ["ok":true] }
            let moved = state.session.service.items[from.item].slides.remove(at: from.slide)
            var insertion = state.session.service.items[to].slides.count
            if let anchor {
                guard let index = state.session.service.items[to].slides.firstIndex(where: { $0.id == anchor }) else { throw StudioError("The destination slide has moved.") }
                insertion = index
            }
            state.session.service.items[to].slides.insert(moved, at: insertion)
            state.session.selectedItemID = state.session.service.items[to].id
            state.session.selectedSlideID = moved.id
            return ["ok":true]
        }
    ]
}

private extension ServicePlan {
    mutating func resolvePlacement(_ record: JSONRecord) throws -> (name: String, theme: SlideTheme?, mediaID: String?) {
        guard ["theme","media_id","data","path"].filter({ record[$0] != nil }).count == 1 else { throw StudioError("Supply a background, a library asset, a file, or the path of a video on this Mac.") }
        if let path = record["path"] as? String {
            // Large videos play from their place on this Mac instead of being copied into the service.
            let linked = try MediaAsset.linked(path: path, name: record["name"] as? String)
            if let existing = media.first(where: { $0.path == linked.path || $0.id == linked.id }) { return (existing.name, nil, existing.id) }
            media.append(linked)
            return (linked.name, nil, linked.id)
        }
        if let name = record["theme"] as? String, let theme = SlideTheme(rawValue: name) { return (name.capitalized, theme, nil) }
        if let id = record["media_id"] as? String {
            guard let asset = media.first(where: { $0.id == id }) else { throw StudioError("This asset is missing from the current service.") }
            return (asset.name, nil, id)
        }
        guard let name = record["name"] as? String, let mime = record["mime_type"] as? String, let encoded = record["data"] as? String,
              let data = MediaAsset.decode(encoded, mime: mime) else { throw StudioError("Choose a supported media file within the import limit.") }
        let id = MediaAsset.identifier(for: data)
        if let asset = media.first(where: { $0.id == id }) {
            guard asset.mimeType == mime else { throw StudioError("Media type and file contents disagree.") }
            return (asset.name, nil, id)
        }
        media.append(MediaAsset(id: id, name: name, mimeType: mime, data: data))
        return (name, nil, id)
    }
}
