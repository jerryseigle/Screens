import Foundation

extension PresentationCommands {
    static let serviceCommands: [CommandDefinition] = libraryCommands + [
        CommandDefinition("new_service", "Add an empty service to the library and select it. Existing plans and live displays are preserved.", [
            CommandField("title", "string", "New service title."),
            CommandField("scheduled_date", "string", "Local service date, YYYY-MM-DD.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            state.session.openService(ServicePlan(scheduledDate: args.raw["scheduled_date"] as? String,
                                                 title: args.string("title"), items: []))
            return ["ok": true]
        },
        CommandDefinition("rename_service", "Update the name and optional scheduled date of the open service.", [
            CommandField("title", "string", "New service name."),
            CommandField("scheduled_date", "string", "Local service date, YYYY-MM-DD.", required: false),
            CommandField("unschedule", "boolean", "Clear the date.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            state.session.service.title = args.string("title")
            if args.flag("unschedule") { state.session.service.scheduledDate = nil }
            else if let day = args.raw["scheduled_date"] as? String { state.session.service.scheduledDate = day }
            return ["ok": true]
        },
        CommandDefinition("create_presentation", "Create an empty presentation at the end of its service section and select it for preparation.", [
            CommandField("title", "string", "New presentation title."),
            CommandField("section", "string", "Service section such as Worship. Defaults to Service.", required: false), kind(), announcementMode("announcement_mode")
        ], result: draftResult, draftEdit: true) { state, args in
            let kind = ItemKind(rawValue: args.string("kind"))
            let item = ServiceItem(title: args.string("title"), section: args.string("section", default: "Service"),
                                   kind: kind ?? .announcement, slides: [],
                                   announcementMode: AnnouncementMode(rawValue: args.string("announcement_mode")) ?? (kind == .announcement ? .include : nil))
            state.session.appendPresentation(item)
            return ["item_id": item.id]
        },
        CommandDefinition("add_presentation", "Insert a prepared presentation and all its slides into the service as one edit. Use unique IDs for new objects. Referenced photos must already exist in the service.",
                          [CommandField("item", schema: itemSchema)], result: draftResult, draftEdit: true) { state, args in
            let item = try StudioJSON.decode(ServiceItem.self, from: args.raw["item"] ?? [:])
            state.session.appendPresentation(item)
            return selectedResult(state.session)
        },
        CommandDefinition("edit_presentation", "Edit a draft presentation or mark it for Announcements while keeping its content type.", [
            itemID, CommandField("title", "string", "New presentation title.", required: false),
            CommandField("section", "string", "Service section.", required: false), kind(), announcementMode("announcement_mode"),
            CommandField("notes", "string", "Presentation notes, as the slide editor's Notes tab shows them: notes for the whole presentation that stage layouts can show. Empty clears them.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            let i = try state.session.itemIndex(args.string("item_id"))
            var item = state.session.service.items[i]
            item.title = args.string("title", default: item.title)
            item.section = args.string("section", default: item.section)
            item.kind = ItemKind(rawValue: args.string("kind")) ?? item.kind
            if let mode = AnnouncementMode(rawValue: args.string("announcement_mode")) { item.announcementMode = mode }
            if let notes = args.raw["notes"] as? String {
                guard notes.count <= 4000 else { throw StudioError("Keep presentation notes under 4000 characters.") }
                item.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
            }
            state.session.service.items[i] = item
            return ["ok": true]
        },
        CommandDefinition("delete_presentation", "Remove a presentation from the editable service. Live snapshots keep playing. This edit can be undone.",
                          [itemID], result: ack, draftEdit: true) { state, args in
            let i = try state.session.itemIndex(args.string("item_id"))
            state.session.service.items.remove(at: i)
            state.session.repairSelection()
            return ["ok": true]
        },
        CommandDefinition("move_presentation", "Move a presentation within the editable service order, optionally assigning its destination section.", [
            itemID, CommandField("to_index", "integer", "Final zero-based position among all service items.", min: 0),
            CommandField("section", "string", "Use the destination section when dropping into another group.", required: false)
        ], result: ack, draftEdit: true) { state, args in
            let source = try state.session.itemIndex(args.string("item_id"))
            let target = args.integer("to_index", default: 0)
            guard state.session.service.items.indices.contains(target) else { throw StudioError("The destination must be in the service order.") }
            var item = state.session.service.items.remove(at: source)
            if let section = args.raw["section"] as? String { item.section = section }
            state.session.service.items.insert(item, at: target)
            return ["ok": true]
        },
        CommandDefinition("select_item", "Open a presentation in the operator workspace and select its first slide. Keeps live outputs unchanged.",
                          [itemID], result: draftResult) { state, args in
            let i = try state.session.itemIndex(args.string("item_id"))
            let item = state.session.service.items[i]
            state.session.selectedItemID = item.id
            state.session.selectedSlideID = item.slides.first?.id
            return selectedResult(state.session)
        },
        CommandDefinition("select_slide", "Select a draft cue in its presentation, keeping every output unchanged.",
                          [slideID], result: draftResult) { state, args in
            let location = try state.session.slideLocation(args.string("slide_id"))
            state.session.selectedItemID = state.session.service.items[location.item].id
            state.session.selectedSlideID = args.string("slide_id")
            return selectedResult(state.session)
        },
        CommandDefinition("import_service", "Add a version 1 Screens document to the service library. Reopening a document with the same ID updates its plan. Select the imported service and preserve the current outputs.",
                          [CommandField("document", schema: serviceSchema)], result: ack, draftEdit: true) { state, args in
            let service = try StudioJSON.decode(ServicePlan.self, from: args.raw["document"] ?? [:])
            state.session.openService(service)
            return ["ok": true]
        },
        CommandDefinition("undo", "Undo the last service, library, or theme edit. Undoing a theme edit updates displays that use that theme.", [], result: ack) { state, _ in
            guard let previous = state.undo.popLast() else { throw StudioError("There is no edit to undo.") }
            let inverse = try previous.restore(in: &state.session)
            state.redo.append(inverse)
            return ["ok": true]
        },
        CommandDefinition("redo", "Reapply the last undone service, library, or theme edit.", [], result: ack) { state, _ in
            guard let following = state.redo.popLast() else { throw StudioError("There is no edit to redo.") }
            let inverse = try following.restore(in: &state.session)
            state.undo.append(inverse)
            return ["ok": true]
        }
    ]
}

extension StudioSession {
    mutating func appendPresentation(_ item: ServiceItem) {
        if let previous = service.items.lastIndex(where: { $0.section == item.section }) {
            service.items.insert(item, at: previous + 1)
        } else {
            service.items.append(item)
        }
        selectedItemID = item.id
        selectedSlideID = item.slides.first?.id
    }
}
