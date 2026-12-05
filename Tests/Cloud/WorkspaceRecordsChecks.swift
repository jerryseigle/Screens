import Foundation
@testable import Screens

/// Checks that a library survives being split into cloud workspace records and put back together, that photo bytes
/// stay out of the records, and that an edit made elsewhere, such as in the browser version, comes back in.
/// Run with Scripts/check-cloud-records.sh after building the Mac app. Pass a records file from the cloud services'
/// changes endpoint to check records from a running workspace too.
@main
struct WorkspaceRecordsChecks {
    @MainActor static func main() throws {
        let session = StudioSession.sample
        let records = try WorkspaceRecords.make(from: session)
        precondition(records.keys.contains { $0.hasPrefix("service:") }, "The open service becomes a record.")
        precondition(!records.values.contains { $0.contains("\"data\":\"iVBOR") || $0.contains("\"data\":\"/9j/") }, "Photo bytes stay out of records.")
        let rebuilt = try WorkspaceRecords.apply(records, to: session)
        let again = try WorkspaceRecords.make(from: rebuilt)
        precondition(again == records, "Records put back together read the same.")

        // An edit made elsewhere arrives as JSON written by another program, with its own spacing and key order.
        guard let key = records.keys.first(where: { $0.hasPrefix("service:") }),
              var service = try JSONSerialization.jsonObject(with: Data(records[key]!.utf8)) as? JSONRecord else { fatalError("No service record.") }
        service["title"] = "Edited in the browser"
        var edited = records
        edited[key] = String(decoding: try JSONSerialization.data(withJSONObject: service, options: .prettyPrinted), as: UTF8.self)
        let changed = try WorkspaceRecords.apply(edited, to: session)
        precondition(changed.service.title == "Edited in the browser", "An edit from elsewhere comes back in.")
        precondition(changed.service.media.map(\.data) == session.service.media.map(\.data), "Photos keep their pictures from this computer.")

        // A computer that never had a photo knows its name but not its picture.
        var bare = session
        bare.service.media = []
        let elsewhere = try WorkspaceRecords.apply(records, to: bare)
        precondition(elsewhere.service.media.allSatisfy { $0.cloudMissing == true || $0.isLinked }, "Photos from another computer are marked as elsewhere.")
        try elsewhere.service.validate()

        if CommandLine.arguments.count > 1 {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            let changes = try JSONSerialization.jsonObject(with: data) as? JSONRecord ?? [:]
            var live = WorkspaceRecords.Records()
            for record in changes["records"] as? [JSONRecord] ?? [] {
                if let key = record["key"] as? String, let text = record["data"] as? String { live[key] = text }
            }
            do { _ = try WorkspaceRecords.apply(live, to: session); print("The workspace's \(live.count) records apply.") }
            catch { print("The workspace's records do not apply: \(error)"); exit(1) }
        }
        print("Verified cloud workspace records: round trip, photo bytes left out and restored, edits from elsewhere, and photos from another computer.")
    }
}
