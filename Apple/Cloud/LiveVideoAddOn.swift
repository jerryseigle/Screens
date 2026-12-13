import Foundation

/// The add-on that carries live video through a network that blocks it. It is bought on the website; its name, price
/// and hours come from Screens Cloud, and this computer keeps none of them.
@MainActor
final class LiveVideoAddOn: ObservableObject {
    static let shared = LiveVideoAddOn()

    struct Info: Equatable {
        let name: String
        let available: Bool
        let active: Bool
        let hours: Int
        let priceText: String
        let hoursUsed: String

        init?(_ record: JSONRecord) {
            guard let name = record["name"] as? String, let cents = record["price"] as? Int else { return nil }
            self.name = name
            available = record["available"] as? Bool ?? false
            active = record["active"] as? Bool ?? false
            hours = record["hours"] as? Int ?? 0
            let dollars = Decimal(cents) / 100
            priceText = dollars.formatted(.currency(code: "USD").precision(.fractionLength(cents % 100 == 0 ? 0 : 2))) + " a " + (record["every"] as? String ?? "month")
            hoursUsed = ((record["used_seconds"] as? Double ?? 0) / 3600).formatted(.number.precision(.fractionLength(0...1)))
        }

        var record: JSONRecord { ["name": name, "available": available, "active": active, "hours": hours, "price": priceText, "hours_used": hoursUsed] }
    }

    @Published private(set) var info: Info?
    /// If a network blocks live video is open in Settings › Remote Control.
    @Published private(set) var explained = false

    private func load() async throws {
        info = (try await CloudAccount.shared.call("GET", "live-video") as? JSONRecord).flatMap(Info.init)
    }

    func register(in store: StudioStore) {
        let state = CommandField.structure([
            CommandField("explained", "boolean", "Whether If a network blocks live video is open in Settings › Remote Control."),
            CommandField("add_on", "object", "The add-on's name, price, hours a month, hours used this month, and whether it is available and active.", required: false)
        ])
        func snapshot() -> JSONRecord {
            var record: JSONRecord = ["explained": explained]
            record["add_on"] = info?.record
            return record
        }
        store.registerNativeAsyncTool(name: "get_live_video_add_on", description: "Read what Settings › Remote Control says about networks that block live video: the add-on that carries it through, its price and hours, and whether this organization has it. It is bought on the website (open_cloud_website billing). Live video that goes straight between two Macs is free.",
                                      inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            try await load()
            return snapshot()
        }
        store.registerNativeTool(name: "explain_live_video", description: "Open or close If a network blocks live video in Settings › Remote Control, which explains the add-on.",
                                 inputs: CommandField.structure([CommandField("visible", "boolean", "Show the explanation.")]), outputSchema: state) { [self] args in
            explained = args["visible"] as? Bool ?? true
            if explained { Task { try? await self.load() } }
            return snapshot()
        }
    }
}
