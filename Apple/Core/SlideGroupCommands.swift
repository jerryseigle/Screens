import Foundation

extension StudioSlide {
    func indicesForSelection(_ objectIDs: [String], includeGroups: Bool) throws -> [Int] {
        let ids = Set(objectIDs)
        guard !ids.isEmpty, ids.count == objectIDs.count else { throw StudioError("Choose one or more distinct objects.") }
        let direct = objects.indices.filter { ids.contains(objects[$0].id) }
        guard direct.count == ids.count else { throw StudioError("One of the selected objects is no longer on this slide.") }
        guard includeGroups else { return direct }
        let groups = Set(direct.compactMap { objects[$0].groupID })
        return objects.indices.filter { ids.contains(objects[$0].id) || objects[$0].groupID.map(groups.contains) == true }
    }

    func movableIndices(_ objectIDs: [String], includeGroups: Bool) throws -> [Int] {
        let indices = try indicesForSelection(objectIDs, includeGroups: includeGroups)
        guard !indices.contains(where: { objects[$0].isLocked }) else {
            throw StudioError("A selected object is locked. Unlock it before moving it.")
        }
        return indices
    }

    func constrainedMove(_ indices: [Int], dx: Double, dy: Double) -> (x: Double, y: Double) {
        let members = indices.map { objects[$0] }
        let xs = members.map(\.x), ys = members.map(\.y)
        return (max(-(xs.min() ?? 0), min(1 - (xs.max() ?? 1), dx)),
                max(-(ys.min() ?? 0), min(1 - (ys.max() ?? 1), dy)))
    }
}

extension PresentationCommands {
    static let selectedObjects = CommandField("object_ids", "array", "Unique slide object IDs from get_service.", items: ["type": "string"])

    static let objectGroupCommands: [CommandDefinition] = [
        CommandDefinition("group_slide_objects", "Group selected objects so they move together on the editor canvas. Existing selected groups are combined. One undo restores the previous grouping.",
                          [slideID, selectedObjects], result: CommandField.structure([CommandField("group_id", "string", "Identifier shared by all group members.")]), draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            var slide = state.session.service.items[p.item].slides[p.slide]
            let indices = try slide.indicesForSelection(args.raw["object_ids"] as? [String] ?? [], includeGroups: true)
            guard indices.count >= 2 else { throw StudioError("Choose at least two objects to group.") }
            let group = UUID().uuidString
            for index in indices { slide.objects[index].groupID = group }
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["group_id": group]
        },
        CommandDefinition("ungroup_slide_objects", "Release all members of the selected objects’ groups while preserving their positions and stacking order.",
                          [slideID, selectedObjects], result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            var slide = state.session.service.items[p.item].slides[p.slide]
            let indices = try slide.indicesForSelection(args.raw["object_ids"] as? [String] ?? [], includeGroups: true)
            for index in indices { slide.objects[index].groupID = nil }
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["ok": true]
        },
        CommandDefinition("move_slide_objects", "Move selected objects and their grouped members together, keeping the distance between their centers. Delta is a fraction of the slide. Movement stops when any center would cross an edge.",
                          [slideID, selectedObjects, CommandField("dx","number","Horizontal change as a fraction of slide width.", min: -2, max: 2),
                           CommandField("dy","number","Vertical change as a fraction of slide height.", min: -2, max: 2)],
                          result: ack, draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            var slide = state.session.service.items[p.item].slides[p.slide]
            let indices = try slide.movableIndices(args.raw["object_ids"] as? [String] ?? [], includeGroups: true)
            let shift = slide.constrainedMove(indices, dx: args.number("dx", default: 0), dy: args.number("dy", default: 0))
            for index in indices {
                slide.objects[index].x += shift.x
                slide.objects[index].y += shift.y
            }
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["ok": true]
        },
        CommandDefinition("duplicate_slide_objects", "Duplicate selected objects and their grouped members in one undoable step. Preserve their relative positions and stacking order, with independent object and group IDs.",
                          [slideID, selectedObjects], result: CommandField.structure([selectedObjects]), draftEdit: true) { state, args in
            let p = try state.session.slideLocation(args.string("slide_id"))
            var slide = state.session.service.items[p.item].slides[p.slide]
            let indices = try slide.indicesForSelection(args.raw["object_ids"] as? [String] ?? [], includeGroups: true)
            let shift = slide.constrainedMove(indices, dx: 0.025, dy: 0.04)
            var copies = indices.map { slide.objects[$0] }.sorted { $0.z < $1.z }.copyWithNewIDs()
            let top = slide.objects.map(\.z).max() ?? -1
            for index in copies.indices {
                copies[index].z = min(10_000, top + index + 1)
                copies[index].x += shift.x
                copies[index].y += shift.y
            }
            slide.objects.append(contentsOf: copies)
            state.session.service.items[p.item].slides[p.slide] = slide
            return ["object_ids": copies.map(\.id)]
        }
    ]
}
