import Foundation

/// Planning Center Live's current item and its time, for stage screens. It reads the plan the open service was
/// imported from, only while a stage box shows it, and at most every five seconds.
@MainActor
final class PlanningCenterLive {
    static let shared = PlanningCenterLive()

    private(set) var itemTitle: String?
    private(set) var itemStartedAt: Date?
    private(set) var itemLength: Double?
    private var planKey: String?
    private var lastRead: Date?
    private var reading = false

    /// The item Planning Center Live is on, read for the service's plan.
    func currentItem(serviceID: String) -> String {
        refresh(serviceID)
        return itemTitle ?? ""
    }

    /// The time left in Planning Center Live's current item, counting below zero once it runs long.
    func itemTimeLeft(serviceID: String, at date: Date) -> String {
        refresh(serviceID)
        guard let itemStartedAt else { return "" }
        let elapsed = date.timeIntervalSince(itemStartedAt)
        guard let itemLength, itemLength > 0 else { return TimerClock.text(elapsed, format: .automatic) }
        return TimerClock.text(itemLength - elapsed, format: .automatic)
    }

    private func refresh(_ serviceID: String) {
        // Imported plans keep Planning Center's service type and plan in their ID.
        let parts = serviceID.split(separator: "/").map(String.init)
        guard parts.count == 3, parts[0] == "planning-center" else { clear(); return }
        let key = parts[1] + "/" + parts[2]
        if key != planKey { clear(); planKey = key }
        guard !reading, lastRead.map({ Date().timeIntervalSince($0) >= 5 }) ?? true else { return }
        reading = true
        lastRead = Date()
        Task { [weak self] in
            let record = try? await PlanningCenterConnection.shared.liveRecord(serviceType: parts[1], plan: parts[2])
            guard let self else { return }
            self.reading = false
            guard self.planKey == key else { return }
            self.read(record)
        }
    }

    private func read(_ record: JSONRecord?) {
        guard let record else { return }
        let included = record["included"] as? [JSONRecord] ?? []
        let relationships = (record["data"] as? JSONRecord)?["relationships"] as? JSONRecord ?? [:]
        let timeID = ((relationships["current_item_time"] as? JSONRecord)?["data"] as? JSONRecord)?["id"] as? String
        guard let timeID, let time = included.first(where: { $0["type"] as? String == "ItemTime" && $0["id"] as? String == timeID }) else {
            itemTitle = nil; itemStartedAt = nil; itemLength = nil
            return
        }
        let timeAttributes = time["attributes"] as? JSONRecord ?? [:]
        let itemID = (((time["relationships"] as? JSONRecord)?["item"] as? JSONRecord)?["data"] as? JSONRecord)?["id"] as? String
        let item = included.first { $0["type"] as? String == "Item" && $0["id"] as? String == itemID }?["attributes"] as? JSONRecord ?? [:]
        itemTitle = item["title"] as? String
        itemStartedAt = (timeAttributes["live_start_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        itemLength = (timeAttributes["length"] as? NSNumber)?.doubleValue ?? (item["length"] as? NSNumber)?.doubleValue
    }

    private func clear() {
        itemTitle = nil; itemStartedAt = nil; itemLength = nil; lastRead = nil; planKey = nil
    }
}
