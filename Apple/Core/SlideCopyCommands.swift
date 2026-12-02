import Foundation

/// A copied slide is self-contained. A destination service can reuse assets by their content IDs.
struct SlideClip: Codable {
    let version: Int
    let slide: StudioSlide
    let media: [MediaAsset]

    init(slide: StudioSlide, service: ServicePlan) {
        version = 1
        self.slide = slide
        let used = slide.referencedMedia
        media = service.media.filter { used.contains($0.id) }
    }

    func validate() throws {
        guard version == 1, Set(media.map(\.id)) == slide.referencedMedia else {
            throw StudioError("This copied slide references incomplete or unsupported media.")
        }
        let item = ServiceItem(title: "Copied slide", section: "Draft", kind: .announcement, slides: [slide])
        try ServicePlan(title: "Clipboard", items: [item], media: media).validate()
    }
}

extension StudioSlide {
    var referencedMedia: Set<String> {
        Set(objects.flatMap(\.referencedMediaIDs) + [backgroundMediaID].compactMap { $0 })
    }

    func independentCopy() -> StudioSlide {
        var copy = self
        copy.id = UUID().uuidString
        copy.objects = objects.copyWithNewIDs()
        // Builds follow their objects to the new IDs, matched by position.
        if let builds {
            let renamed = Dictionary(uniqueKeysWithValues: zip(objects.map(\.id), copy.objects.map(\.id)))
            copy.builds = builds.map { build in var moved = build; moved.id = UUID().uuidString; moved.objectIDs = build.objectIDs.compactMap { renamed[$0] }; return moved }
        }
        // A legacy clipboard slide has no surrounding cues to infer a repeated theme from.
        // Record its visible assignment now so reopening the destination cannot reinterpret it.
        if copy.triggersTheme == nil { copy.triggersTheme = true }
        return copy
    }
}

extension Array where Element == SlideObject {
    func copyWithNewIDs() -> [SlideObject] {
        let newIDs = Dictionary(uniqueKeysWithValues: map { ($0.id, UUID().uuidString) })
        var groups: [String: String] = [:]
        return map { original in
            var copy = original
            copy.id = newIDs[original.id]!
            copy.remapVisibilityReferences(using: newIDs)
            if let group = original.groupID {
                if groups[group] == nil { groups[group] = UUID().uuidString }
                copy.groupID = groups[group]
            }
            return copy
        }
    }
}

extension SlideObject {
    mutating func remapVisibilityReferences(using newIDs: [String: String]) {
        guard var rule = visibility else { return }
        for index in rule.conditions.indices where rule.conditions[index].kind == .objectText {
            if let source = rule.conditions[index].objectID, let destination = newIDs[source] {
                rule.conditions[index].objectID = destination
            }
        }
        visibility = rule
    }
}

extension PresentationCommands {
    static let slideClipSchema = CommandField.structure([
        CommandField("version", "integer", "Slide clipboard format version."),
        CommandField("slide", schema: slideSchema),
        CommandField("media", "array", "All assets used by the copied slide.", items: assetDocument)
    ])
    static let pasteTarget = [
        itemID, CommandField("after_slide_id", "string", "Insert after this slide in the target presentation. Omit to append.", required: false)
    ]
    static let clipboardCommands: [CommandDefinition] = [
        CommandDefinition("export_slide_clip", "Copy one slide and its required media into a portable payload. Pass the clip to paste_slide_clip to make an independent copy, including into a different service.",
                          [slideID], result: wrap("clip", slideClipSchema), readOnly: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            let clip = SlideClip(slide: state.session.service.items[p.item].slides[p.slide], service: state.session.service)
            return ["clip": try StudioJSON.dictionary(clip)]
        },
        CommandDefinition("paste_slide_clip", "Insert a copied slide in the specified presentation and select it. Its slide, object and group IDs are regenerated. Matching media are reused. Undo removes the paste in one step.",
                          pasteTarget + [CommandField("clip", schema: slideClipSchema)], result: draftResult, draftEdit: true) { state, args in
            let i = try state.session.itemIndex(args.string("item_id"))
            let item = state.session.service.items[i]
            var insertAt = item.slides.count
            if let id = args.raw["after_slide_id"] as? String {
                guard let previous = item.slides.firstIndex(where: { $0.id == id }) else {
                    throw StudioError("Choose a slide in the destination presentation.")
                }
                insertAt = previous + 1
            }
            let clip = try StudioJSON.decode(SlideClip.self, from: args.raw["clip"] ?? [:])
            try clip.validate()
            let existing = Set(state.session.service.media.map(\.id))
            state.session.service.media.append(contentsOf: clip.media.filter { !existing.contains($0.id) })
            let copy = clip.slide.independentCopy()
            state.session.service.items[i].slides.insert(copy, at: insertAt)
            state.session.selectedItemID = item.id
            state.session.selectedSlideID = copy.id
            return selectedResult(state.session)
        }
    ]
}
