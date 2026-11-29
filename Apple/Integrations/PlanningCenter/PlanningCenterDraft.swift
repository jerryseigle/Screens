import Foundation

enum PlanningCenterDraft {
    static func id(serviceType: String, plan: String) -> String { "planning-center/\(serviceType)/\(plan)" }
    /// Planning headers group the following items. Operator-only notes and licensed attachments
    /// are deliberately never projected as slide text.
    static func make(serviceType: PlanningRecord, plan: PlanningRecord, records: [PlanningRecord], matching local: ServicePlan) throws -> ServicePlan {
        let positionOrder = ["pre": 0, "during": 1, "post": 2]
        let ordered = records.enumerated().sorted { left, right in
            let a = left.element.attributes, b = right.element.attributes
            let aPosition = positionOrder[a.servicePosition ?? "during"] ?? 1
            let bPosition = positionOrder[b.servicePosition ?? "during"] ?? 1
            if aPosition != bPosition { return aPosition < bPosition }
            if a.sequence != b.sequence { return (a.sequence ?? .max) < (b.sequence ?? .max) }
            return left.offset < right.offset
        }
        var items: [ServiceItem] = []
        let localItems = Dictionary(uniqueKeysWithValues: local.items.map { ($0.id, $0) })
        var sectionName = ""
        var lastPosition = ""
        var seen = Set<String>()
        for (_, record) in ordered {
            guard seen.insert(record.id).inserted else { continue }
            let position = record.attributes.servicePosition ?? "during"
            if position != lastPosition {
                sectionName = ["pre": "Before service", "post": "After service"][position] ?? "Service"
                lastPosition = position
            }
            let title = record.name
            let type = record.attributes.itemType?.lowercased()
            if type == "header" { sectionName = title; continue }
            let id = "pc-\(serviceType.id)-\(plan.id)-\(record.id)"
            var item: ServiceItem
            if let prior = localItems[id] {
                item = prior
                item.title = title
                item.section = sectionName
            } else {
                let slide = StudioSlide(id: "\(id)-title", label: "Title", theme: .ink, objects: [
                    TextObject(id: "\(id)-text", text: title)
                ], triggersTheme: false)
                item = ServiceItem(id: id, title: title, section: sectionName,
                                   kind: type == "song" ? .song : .announcement, slides: [slide])
            }
            items.append(item)
        }
        guard !items.isEmpty else { throw StudioError("This plan has no service items to import.") }
        let used = Set(items.flatMap(\.usedMediaIDs))
        let date = plan.attributes.dates?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = plan.attributes.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = [base.isEmpty ? serviceType.name : base, date].filter { !$0.isEmpty }.joined(separator: " · ")
        let day = plan.attributes.sortDate.map { String($0.prefix(10)) }
        let result = ServicePlan(id: id(serviceType: serviceType.id, plan: plan.id),
                                 scheduledDate: day.flatMap { ServiceSchedule.date($0) == nil ? nil : $0 },
                                 title: name, items: items, media: local.media.filter { used.contains($0.id) })
        try result.validate(previousMedia: local.media)
        return result
    }
}
