import Foundation
@testable import Screens

/// Checks how the Mac app moves files to and from Google Drive, against the stand-in for Google on this computer: a
/// file in several stretches, carrying on with an upload that stopped partway, and a full Drive.
/// Run with Scripts/check-drive-transfers.sh after building the Mac app.
@main
struct DriveTransferChecks {
    @MainActor static func main() async throws {
        let origin = CommandLine.arguments[1]
        CloudMedia.driveOrigin = origin
        let media = CloudMedia.shared
        media.drivePass = ("pass", Date().addingTimeInterval(3600))
        media.place = CloudStoragePlace(["kind": "google_drive", "setup_id": "this-setup"])

        func post(_ path: String, _ body: JSONRecord, headers: [String: String] = [:]) async throws -> (JSONRecord, HTTPURLResponse) {
            var request = URLRequest(url: URL(string: origin + path)!)
            request.httpMethod = "POST"
            request.setValue("Bearer pass", forHTTPHeaderField: "authorization")
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await URLSession.shared.upload(for: request, from: JSONSerialization.data(withJSONObject: body))
            return (try JSONSerialization.jsonObject(with: data) as? JSONRecord ?? [:], response as! HTTPURLResponse)
        }
        func stored(_ id: String) async throws -> CloudMediaFile {
            var parts = URLComponents(string: origin + "/drive/v3/files")!
            parts.queryItems = [.init(name: "spaces", value: "appDataFolder"), .init(name: "q", value: "key='setup' and value='this-setup' key='media' and value='\(id)'")]
            var request = URLRequest(url: parts.url!)
            request.setValue("Bearer pass", forHTTPHeaderField: "authorization")
            let (data, _) = try await URLSession.shared.data(for: request)
            let files = (try JSONSerialization.jsonObject(with: data) as? JSONRecord)?["files"] as? [JSONRecord] ?? []
            precondition(files.count == 1, "Drive has one copy of \(id), and has \(files.count).")
            let size = Int64(files[0]["size"] as? String ?? "") ?? 0
            return CloudMediaFile(["workspace_id": "w", "media_id": id, "name": id, "byte_count": size, "drive_id": files[0]["id"] ?? ""])!
        }

        // Larger than one stretch, so it goes up in three.
        let bytes = Data((0..<(20 * 1024 * 1024)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try bytes.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try await media.upload(CloudMediaUpload(workspaceID: "w", mediaID: "long", name: "Long.mov", mimeType: "video/quicktime", file: file), to: .googleDrive)
        let down = try await media.fetch(try await stored("long"), from: .googleDrive)
        let downBytes = try Data(contentsOf: down)
        precondition(downBytes == bytes, "A long video comes back exactly as it went up.")
        try? FileManager.default.removeItem(at: down)

        // Screens closed after the first stretch went up.
        let (_, started) = try await post("/upload/drive/v3/files?uploadType=resumable", ["name": "Half.mov", "mimeType": "video/quicktime", "appProperties": ["setup": "this-setup", "workspace": "w", "media": "half"]],
                                          headers: ["x-upload-content-length": String(bytes.count)])
        let address = started.value(forHTTPHeaderField: "location")!
        var first = URLRequest(url: URL(string: address)!)
        first.httpMethod = "PUT"
        first.setValue("bytes 0-\(CloudMedia.driveChunk - 1)/\(bytes.count)", forHTTPHeaderField: "content-range")
        _ = try await URLSession.shared.upload(for: first, from: bytes.prefix(Int(CloudMedia.driveChunk)))
        media.ledgerWorkspace = "w"
        media.ledger.uploads["half"] = .init(address: address, total: Int64(bytes.count))
        defer { try? FileManager.default.removeItem(at: WorkspaceSync.folder.appendingPathComponent("media-w.json")) }
        try await media.upload(CloudMediaUpload(workspaceID: "w", mediaID: "half", name: "Half.mov", mimeType: "video/quicktime", file: file), to: .googleDrive)
        precondition(media.ledger.uploads["half"] == nil, "A finished upload is no longer waiting.")
        let resumed = try await media.fetch(try await stored("half"), from: .googleDrive)
        let resumedBytes = try Data(contentsOf: resumed)
        precondition(resumedBytes == bytes, "An upload that stopped carries on without sending anything twice.")
        try? FileManager.default.removeItem(at: resumed)

        _ = try await post("/control", ["full": true])
        do {
            try await media.upload(CloudMediaUpload(workspaceID: "w", mediaID: "late", name: "Late.mov", mimeType: "video/quicktime", file: file), to: .googleDrive)
            preconditionFailure("A full Drive refuses the file.")
        } catch { precondition(error as? CloudTransferProblem == .full, "A full Drive is named as full, not as \(error).") }
        print("Verified Google Drive transfers: long videos, carrying on after a stop, and a full Drive.")
    }
}
