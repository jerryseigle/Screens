import Foundation

/// Where a library photo or video is used in the service: slide media cues, image and video objects, and media fills.
struct MediaUses: Equatable {
    enum Kind: String, CaseIterable { case slideMedia = "slide_media", object, fill }
    struct Location: Hashable {
        let kind: Kind
        let itemID: String
        let slideID: String
        let objectID: String?

        var record: JSONRecord {
            var result: JSONRecord = ["kind": kind.rawValue, "item_id": itemID, "slide_id": slideID]
            result["object_id"] = objectID
            return result
        }
    }
    var locations: [Location] = []
    var backgrounds: Int { locations.filter { $0.kind == .slideMedia }.count }
    var objects: Int { locations.filter { $0.kind == .object }.count }
    var fills: Int { locations.filter { $0.kind == .fill }.count }
    var total: Int { locations.count }

    var record: JSONRecord {
        ["slide_media": backgrounds, "objects": objects, "fills": fills, "total": total, "locations": locations.map(\.record)]
    }

    /// Plain words for a confirmation, such as "the media of 2 slides and 1 object".
    var summary: String {
        func count(_ value: Int, _ one: String, _ many: String) -> String? { value == 0 ? nil : "\(value) " + (value == 1 ? one : many) }
        let parts = [count(backgrounds, "slide's media", "slides' media"), count(objects, "picture or video object", "picture or video objects"),
                     count(fills, "shape fill", "shape fills")].compactMap { $0 }
        return parts.joined(separator: ", ")
    }

    static let schema = CommandField.structure([
        CommandField("slide_media", "integer", "Slides that start this media when they are taken."),
        CommandField("objects", "integer", "Image and video objects that show it."),
        CommandField("fills", "integer", "Shapes and text boxes filled with it."),
        CommandField("total", "integer", "All of the uses together."),
        CommandField("locations", "array", "Affected slide cues, objects and fills in service order.", items: CommandField.structure([
            CommandField("kind", "string", "How the slide references this file.", choices: Kind.allCases.map(\.rawValue)),
            PresentationCommands.itemID, PresentationCommands.slideID,
            CommandField("object_id", "string", "Object showing or filled with the file.", required: false)
        ]))
    ])
}

extension ServicePlan {
    func uses(ofMedia id: String) -> MediaUses {
        var uses = MediaUses()
        for item in items {
            for slide in item.slides {
                func record(_ kind: MediaUses.Kind, objectID: String? = nil) {
                    uses.locations.append(.init(kind: kind, itemID: item.id, slideID: slide.id, objectID: objectID))
                }
                if slide.backgroundMediaID == id { record(.slideMedia) }
                for object in slide.objects {
                    if object.mediaID == id { record(.object, objectID: object.id) }
                    if object.style?.text("fill_media_id") == id { record(.fill, objectID: object.id) }
                }
            }
        }
        return uses
    }

    /// Takes the media out of every slide: slide media cues end, image and video objects showing it are removed,
    /// and media fills go back to no fill.
    mutating func clearUses(ofMedia id: String) {
        for item in items.indices {
            for slide in items[item].slides.indices {
                if items[item].slides[slide].backgroundMediaID == id {
                    items[item].slides[slide].backgroundMediaID = nil
                    items[item].slides[slide].triggersTheme = false
                }
                items[item].slides[slide].objects.removeAll { $0.mediaID == id }
                for object in items[item].slides[slide].objects.indices where items[item].slides[slide].objects[object].style?.text("fill_media_id") == id {
                    items[item].slides[slide].objects[object].style?.set("fill_media_id", nil)
                    if items[item].slides[slide].objects[object].style?.text("fill_style") == ObjectFillKind.media.rawValue {
                        items[item].slides[slide].objects[object].style?.set("fill_style", .text(ObjectFillKind.none.rawValue))
                    }
                }
            }
        }
    }
}

extension PresentationCommands {
    static let mediaRemovalCommands: [CommandDefinition] = [
        CommandDefinition("get_media_uses", "List each slide and object that uses a library image or video before removing it, with totals by use.",
                          [CommandField("media_id", "string", "Library asset ID from list_media.")], result: MediaUses.schema, readOnly: true) { state, args in
            let id = args.string("media_id")
            guard state.session.service.media.contains(where: { $0.id == id }) else { throw StudioError("Choose an image or video in this service's library.") }
            return state.session.service.uses(ofMedia: id).record
        },
        CommandDefinition("remove_media", "Remove an image or video from this service's library, like Remove from Library in the Media bin. Media that slides still use is kept unless clear_uses is true, which also ends those slides' media cues, removes the image and video objects that show it and clears media fills. One undo step. Theme layouts keep their own copy.",
                          [CommandField("media_id", "string", "Library asset ID from list_media."),
                           CommandField("clear_uses", "boolean", "Also take the media out of every slide that uses it. Default false.", required: false)],
                          result: CommandField.structure([CommandField("removed", "boolean", "The media left the library."),
                                                          CommandField("cleared", schema: MediaUses.schema)]), draftEdit: true) { state, args in
            let id = args.string("media_id")
            guard let asset = state.session.service.media.first(where: { $0.id == id }) else { throw StudioError("Choose an image or video in this service's library.") }
            let uses = state.session.service.uses(ofMedia: id)
            if uses.total > 0 {
                guard args.flag("clear_uses") else {
                    throw StudioError("“\(asset.name)” is used by \(uses.summary). Remove it with clear_uses to take it out of those slides too.")
                }
                state.session.service.clearUses(ofMedia: id)
            }
            state.session.service.media.removeAll { $0.id == id }
            return ["removed": true, "cleared": uses.record]
        }
    ]
}
