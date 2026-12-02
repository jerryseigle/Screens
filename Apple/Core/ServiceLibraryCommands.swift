import Foundation

enum ServiceSchedule {
    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current
        return value
    }

    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard key.utf8.count == 10, parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              self.key(date) == key else { return nil }
        return date
    }

    static func key(_ date: Date) -> String {
        let bits = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", bits.year!, bits.month!, bits.day!)
    }
}

struct LibraryPresentation: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var sourceServiceID: String
    var item: ServiceItem
    var media: [MediaAsset]
}

extension ServiceItem {
    var usedMediaIDs: Set<String> {
        Set(slides.flatMap(\.referencedMedia))
    }

    func independentCopy() -> ServiceItem {
        var copy = self
        copy.id = UUID().uuidString
        copy.slides = slides.map { $0.independentCopy() }
        // Song timing follows its slides to their new IDs.
        if var timing = copy.timing {
            let renamed = Dictionary(uniqueKeysWithValues: zip(slides.map(\.id), copy.slides.map(\.id)))
            timing.cues = timing.cues.compactMap { cue in renamed[cue.slideID].map { var moved = cue; moved.slideID = $0; return moved } }
            copy.timing = timing
        }
        return copy
    }
}

extension ServicePlan {
    var providerName: String { id.hasPrefix("planning-center/") ? "Planning Center" : "Screens" }
}

extension StudioSession {
    var scheduledServices: [ServicePlan] {
        ((archivedServices ?? []) + [service]).sorted {
            let a = $0.scheduledDate ?? "", b = $1.scheduledDate ?? ""
            if a != b { return a < b }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    mutating func openService(_ next: ServicePlan) {
        var others = (archivedServices ?? []).filter { $0.id != next.id && $0.id != service.id }
        if service.id != next.id { others.append(service) }
        archivedServices = others.isEmpty ? nil : others
        service = next
        selectedItemID = nil
        selectedSlideID = nil
        repairSelection()
    }

    func validateServiceLibrary() throws {
        var serviceIDs = Set([service.id])
        for archived in archivedServices ?? [] {
            guard serviceIDs.insert(archived.id).inserted else { throw StudioError("The library has two plans with the same ID.") }
            try archived.validate()
        }
        var libraryIDs = Set<String>()
        for entry in savedPresentations ?? [] {
            guard libraryIDs.insert(entry.id).inserted else { throw StudioError("The library has duplicate presentation IDs.") }
            try ServicePlan(title: entry.item.title, items: [entry.item], media: entry.media).validate()
        }
    }
}

extension PresentationCommands {
    private static let libraryItemID = CommandField("library_id", "string", "ID of a saved library presentation.")
    private static let planID = CommandField("service_id", "string", "ID from list_services.")
    static let libraryCommands: [CommandDefinition] = [
        CommandDefinition("list_services", "List plans saved on this device, including imported Planning Center plans, in service date order.", [],
                          result: wrap("services", ["type": "array", "items": CommandField.structure([
                            planID, CommandField("title","string","Service name."), CommandField("provider","string","Plan source."),
                            CommandField("selected","boolean","This service is open."),
                            CommandField("scheduled_date","string","Local service date.", required: false)
                          ])]), readOnly: true) { state, _ in
            ["services": state.session.scheduledServices.map { plan -> JSONRecord in
                var output: JSONRecord = ["service_id":plan.id, "title":plan.title, "provider":plan.providerName,
                                          "selected":state.session.service.id == plan.id]
                if let day = plan.scheduledDate { output["scheduled_date"] = day }
                return output
            }]
        },
        CommandDefinition("open_library_service", "Open a saved plan for preparation without changing any live display. The previous service stays in the library.",
                          [planID], result: ack) { state, args in
            let id = args.string("service_id")
            guard state.session.service.id != id else { return ["ok":true] }
            guard let plan = state.session.archivedServices?.first(where: { $0.id == id }) else { throw StudioError("That service is no longer in the library.") }
            state.session.openService(plan)
            state.undo.removeAll()
            state.redo.removeAll()
            return ["ok":true]
        },
        CommandDefinition("list_library_presentations", "Find saved, reusable presentations by name. Their original service may have changed since they were saved.", [
            CommandField("query","string","Optional title search.",required:false)
        ], result: wrap("presentations", ["type":"array","items":CommandField.structure([
            libraryItemID, CommandField("title","string","Presentation name."), kind(true),
            CommandField("slides","integer","Number of slides.")
        ])]), readOnly:true) { state,args in
            let q = args.string("query")
            return ["presentations": (state.session.savedPresentations ?? []).filter { q.isEmpty || $0.item.title.localizedCaseInsensitiveContains(q) }.map {
                ["library_id":$0.id,"title":$0.item.title,"kind":$0.item.kind.rawValue,"slides":$0.item.slides.count] as JSONRecord
            }]
        },
        CommandDefinition("save_library_presentation", "Save a reusable copy of a service presentation with its artwork. Saving the same presentation again updates its library copy.",
                          [itemID, CommandField("source_service_id","string","Source service. Defaults to the open service.",required:false)],
                          result: CommandField.structure([libraryItemID]), draftEdit: true) { state,args in
            let source = args.string("source_service_id", default: state.session.service.id)
            guard let plan = state.session.scheduledServices.first(where: { $0.id == source }),
                  let item = plan.items.first(where: { $0.id == args.string("item_id") }) else { throw StudioError("The source presentation no longer exists.") }
            let used = item.usedMediaIDs
            var entry = LibraryPresentation(sourceServiceID: plan.id, item: item,
                                            media: plan.media.filter { used.contains($0.id) })
            var saved = state.session.savedPresentations ?? []
            if let index = saved.firstIndex(where: { $0.item.id == item.id && $0.sourceServiceID == entry.sourceServiceID }) {
                entry.id = saved[index].id
                saved[index] = entry
            }
            else { saved.append(entry) }
            state.session.savedPresentations = saved
            return ["library_id": entry.id]
        },
        CommandDefinition("move_library_presentation", "Reorder a saved item in the presentation library without changing any service order.",
                          [libraryItemID, CommandField("to_index","integer","Final zero-based position in saved items.",min:0)], result:ack, draftEdit:true) { state,args in
            var entries = state.session.savedPresentations ?? []
            let position = args.integer("to_index", default:0)
            guard let from = entries.firstIndex(where: { $0.id == args.string("library_id") }), entries.indices.contains(position) else {
                throw StudioError("Choose a saved item and a position within the library.")
            }
            let entry = entries.remove(at:from)
            entries.insert(entry, at:position)
            state.session.savedPresentations = entries
            return ["ok":true]
        },
        CommandDefinition("remove_library_presentation", "Remove a saved library copy. Copies already used in services remain available.",
                          [libraryItemID], result:ack, draftEdit:true) { state,args in
            guard var entries = state.session.savedPresentations, let index = entries.firstIndex(where: { $0.id == args.string("library_id") }) else {
                throw StudioError("That library copy no longer exists.")
            }
            entries.remove(at:index)
            state.session.savedPresentations = entries.isEmpty ? nil : entries
            return ["ok":true]
        },
        CommandDefinition("reuse_presentation", "Insert a separate editable copy from the library or another service. The copy includes its media and has new slide and object IDs.", [
            CommandField("source_service_id","string","Source service ID. Omit to use a saved library presentation.",required:false),
            itemID, CommandField("before_id","string","Insert before this service item and use its section.",required:false)
        ], result: draftResult,draftEdit:true) { state,args in
            let id = args.string("item_id")
            let source: ServiceItem, media: [MediaAsset]
            if let sourceID = args.raw["source_service_id"] as? String {
                guard let other = state.session.scheduledServices.first(where: { $0.id == sourceID }),
                      let item = other.items.first(where: { $0.id == id }) else { throw StudioError("The source presentation no longer exists.") }
                source = item
                let used = item.usedMediaIDs
                media = other.media.filter { used.contains($0.id) }
            } else {
                guard let entry = state.session.savedPresentations?.first(where: { $0.id == id }) else { throw StudioError("The saved presentation no longer exists.") }
                source = entry.item; media = entry.media
            }
            var copy = source.independentCopy()
            let existing = Set(state.session.service.media.map(\.id))
            state.session.service.media.append(contentsOf: media.filter { !existing.contains($0.id) })
            if let before = args.raw["before_id"] as? String {
                let index = try state.session.itemIndex(before)
                copy.section = state.session.service.items[index].section
                state.session.service.items.insert(copy, at: index)
                state.session.selectedItemID = copy.id
                state.session.selectedSlideID = copy.slides.first?.id
            } else { state.session.appendPresentation(copy) }
            return selectedResult(state.session)
        }
    ]
}
