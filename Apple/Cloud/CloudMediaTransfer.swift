import Foundation

/// What media sync remembers about one workspace on this computer, so an unfinished upload continues, a deletion made
/// while offline goes out later, and a deletion made elsewhere is carried out once.
struct CloudMediaLedger: Codable {
    /// An upload to Google Drive that stopped partway: Google's own address for it, which lasts about a week.
    struct Unfinished: Codable { var address: String; var total: Int64 }
    /// An image, video or audio file deleted here that the cloud services haven't heard about yet.
    struct Pending: Codable { var name: String; var mimeType: String; var byteCount: Int64; var restore: String? }

    var uploads: [String: Unfinished] = [:]
    var pending: [String: Pending] = [:]
    /// Deletions this computer has carried out, by when each was made.
    var handled: [String: String] = [:]
    /// Deletions made on this computer.
    var mine: Set<String> = []
    /// What the storage held the last time it was read, and which storage that was.
    var stored: Set<String> = []
    var storedIn: String?
    /// Files that were in the storage and went missing without being deleted in Screens.
    var lost: Set<String> = []
}

/// A problem that stops every transfer, not just one file.
enum CloudTransferProblem: LocalizedError, Equatable {
    case full, unreachable, signedOut(String)

    var errorDescription: String? {
        switch self {
        case .full: "Your storage is full. Services and slides still sync. Get more storage, or delete media you don't need."
        case .unreachable: "Screens couldn't reach the storage. Check the internet connection; it tries again on its own."
        case .signedOut(let message): message
        }
    }
}

/// One file to store, from the library, a place on this Mac or a downloaded copy.
struct CloudMediaUpload {
    enum Source { case data(Data), file(URL) }
    var workspaceID: String
    var mediaID: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var source: Source
}

extension CloudMediaUpload {
    init(workspaceID: String, mediaID: String, name: String, mimeType: String, file: URL) {
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0
        self.init(workspaceID: workspaceID, mediaID: mediaID, name: name, mimeType: mimeType, byteCount: size, source: .file(file))
    }

    init(_ asset: MediaAsset, workspaceID: String) {
        let file = asset.path.map { URL(fileURLWithPath: $0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? asset.cloudCopy
        if asset.data.isEmpty, let file {
            self.init(workspaceID: workspaceID, mediaID: asset.id, name: asset.name, mimeType: asset.mimeType, file: file)
        } else {
            self.init(workspaceID: workspaceID, mediaID: asset.id, name: asset.name, mimeType: asset.mimeType, byteCount: Int64(asset.data.count), source: .data(asset.data))
        }
    }

    /// One stretch of the file, read off the main thread so a large video never holds up the service.
    func chunk(at offset: Int64, length: Int) async throws -> Data {
        switch source {
        case .data(let data):
            return data.subdata(in: data.startIndex + Int(offset)..<data.startIndex + Int(offset) + length)
        case .file(let url):
            return try await Task.detached(priority: .utility) {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(offset))
                let data = try handle.read(upToCount: length) ?? Data()
                guard data.count == length else { throw StudioError("\(url.lastPathComponent) changed while it was uploading. It's sent again on the next sync.") }
                return data
            }.value
        }
    }
}

/// Sending and fetching the files: straight to and from Google Drive with a short pass, or through the cloud services
/// to Cloudflare.
extension CloudMedia {
    /// Changed only by the checks, which run against a stand-in on this computer.
    static var driveOrigin = "https://www.googleapis.com"
    /// Google wants every stretch but the last to be a whole number of 256 KB.
    static let driveChunk: Int64 = 8 * 1024 * 1024

    // MARK: What this computer remembers

    private func ledgerURL(_ workspace: String) -> URL { WorkspaceSync.folder.appendingPathComponent("media-\(workspace).json") }

    func openLedger(_ workspace: String) {
        guard ledgerWorkspace != workspace else { return }
        ledger = (try? JSONDecoder().decode(CloudMediaLedger.self, from: Data(contentsOf: ledgerURL(workspace)))) ?? CloudMediaLedger()
        ledgerWorkspace = workspace
    }

    func saveLedger() {
        guard let workspace = ledgerWorkspace else { return }
        try? FileManager.default.createDirectory(at: WorkspaceSync.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(ledger).write(to: ledgerURL(workspace), options: .atomic)
    }

    // MARK: Requests

    private func cloudRequest(_ method: String, _ path: String, headers: [String: String] = [:]) throws -> URLRequest {
        guard let address = cloud.settings.address, let url = URL(string: address + path) else {
            throw StudioError("This computer is not joined to a cloud setup.")
        }
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = method
        if let token = cloud.deviceToken { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    private func send(_ request: URLRequest, body: Data) async throws -> JSONRecord {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.upload(for: request, from: body) } catch { throw CloudTransferProblem.unreachable }
        let value = (try? JSONSerialization.jsonObject(with: data)) as? JSONRecord ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw StudioError(value["error"] as? String ?? "The cloud services answered with an error (\(status)).") }
        return value
    }

    /// A pass for Google Drive from the setup's own cloud services, kept until shortly before it ends.
    private func pass(fresh: Bool = false) async throws -> String {
        if !fresh, let drivePass, drivePass.expires > Date().addingTimeInterval(120) { return drivePass.token }
        let result: JSONRecord
        do { result = try await cloud.call("GET", "/api/storage/pass") as? JSONRecord ?? [:] }
        catch { throw CloudTransferProblem.signedOut(error.localizedDescription) }
        guard let token = result["token"] as? String else { throw CloudTransferProblem.unreachable }
        drivePass = (token, ISO8601DateFormatter.withFractions.date(from: result["expires_at"] as? String ?? "") ?? Date().addingTimeInterval(300))
        return token
    }

    /// Sends a request to Google with a pass, getting a new pass once if Google ended the old one early.
    private func drive(_ request: URLRequest, body: Data) async throws -> (JSONRecord, HTTPURLResponse) {
        for attempt in 0..<2 {
            var request = request
            request.setValue("Bearer \(try await pass(fresh: attempt == 1))", forHTTPHeaderField: "authorization")
            let data: Data, response: URLResponse
            do { (data, response) = try await URLSession.shared.upload(for: request, from: body) } catch { throw CloudTransferProblem.unreachable }
            guard let answer = response as? HTTPURLResponse else { throw CloudTransferProblem.unreachable }
            if answer.statusCode == 401, attempt == 0 { continue }
            return ((try? JSONSerialization.jsonObject(with: data)) as? JSONRecord ?? [:], answer)
        }
        throw CloudTransferProblem.unreachable
    }

    private static func driveProblem(_ body: JSONRecord, _ answer: HTTPURLResponse, name: String) -> Error {
        let reasons = ((body["error"] as? JSONRecord)?["errors"] as? [JSONRecord] ?? []).compactMap { $0["reason"] as? String }
        if reasons.contains("storageQuotaExceeded") { return CloudTransferProblem.full }
        if answer.statusCode == 429 || answer.statusCode >= 500 || reasons.contains(where: { $0.localizedCaseInsensitiveContains("rateLimit") }) { return CloudTransferProblem.unreachable }
        return StudioError("Google Drive didn't accept \(name) (\(answer.statusCode)). Screens tries again on its own.")
    }

    // MARK: Uploading

    func upload(_ file: CloudMediaUpload, to kind: CloudStorageKind) async throws {
        guard file.byteCount > 0 else { throw StudioError("\(file.name) is empty, so it wasn't uploaded.") }
        transfer = Transfer(mediaID: file.mediaID, name: file.name, upload: true, sent: 0, total: file.byteCount)
        switch kind {
        case .googleDrive: try await uploadToDrive(file)
        case .cloudflare: try await uploadToCloudflare(file)
        }
    }

    /// Google's resumable upload: Google gives the upload an address, the file goes up in stretches, and one that
    /// stops partway carries on from what arrived, even after Screens opens again.
    private func uploadToDrive(_ file: CloudMediaUpload) async throws {
        let resumable = ledgerWorkspace == file.workspaceID
        var offset: Int64 = 0
        var address: URL?
        if resumable, let saved = ledger.uploads[file.mediaID], saved.total == file.byteCount, let url = URL(string: saved.address) {
            var ask = URLRequest(url: url, timeoutInterval: 60)
            ask.httpMethod = "PUT"
            ask.setValue("bytes */\(file.byteCount)", forHTTPHeaderField: "content-range")
            let (_, answer) = try await drive(ask, body: Data())
            if answer.statusCode == 308 { address = url; offset = Self.received(answer) }
            else if (200..<300).contains(answer.statusCode) { try await finishDriveUpload(file, resumable: resumable); return }
        }
        if address == nil {
            var start = URLRequest(url: URL(string: Self.driveOrigin + "/upload/drive/v3/files?uploadType=resumable&fields=id")!, timeoutInterval: 60)
            start.httpMethod = "POST"
            start.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "content-type")
            start.setValue(file.mimeType, forHTTPHeaderField: "x-upload-content-type")
            start.setValue(String(file.byteCount), forHTTPHeaderField: "x-upload-content-length")
            let about: JSONRecord = ["name": file.name, "mimeType": file.mimeType, "parents": ["appDataFolder"], "description": cloud.settings.computerName,
                                     "appProperties": ["setup": place?.setupID ?? "", "workspace": file.workspaceID, "media": file.mediaID]]
            let (body, answer) = try await drive(start, body: try JSONSerialization.data(withJSONObject: about))
            guard answer.statusCode == 200, let location = answer.value(forHTTPHeaderField: "location"), let url = URL(string: location) else {
                throw Self.driveProblem(body, answer, name: file.name)
            }
            address = url
            if resumable {
                ledger.uploads[file.mediaID] = .init(address: location, total: file.byteCount)
                saveLedger()
            }
        }
        guard let address else { return }
        while offset < file.byteCount {
            transfer?.sent = offset
            let length = Int(min(Self.driveChunk, file.byteCount - offset))
            let chunk = try await file.chunk(at: offset, length: length)
            var put = URLRequest(url: address, timeoutInterval: 300)
            put.httpMethod = "PUT"
            put.setValue(file.mimeType, forHTTPHeaderField: "content-type")
            put.setValue("bytes \(offset)-\(offset + Int64(length) - 1)/\(file.byteCount)", forHTTPHeaderField: "content-range")
            let (body, answer) = try await drive(put, body: chunk)
            if (200..<300).contains(answer.statusCode) { break }
            guard answer.statusCode == 308 else {
                // Google forgot this upload, so the next try starts over.
                if [404, 410].contains(answer.statusCode) { ledger.uploads[file.mediaID] = nil; saveLedger() }
                throw Self.driveProblem(body, answer, name: file.name)
            }
            let next = Self.received(answer)
            // Google kept none of it. Stopping here tries again later instead of sending the same stretch forever.
            guard next > offset else { throw CloudTransferProblem.unreachable }
            offset = next
        }
        try await finishDriveUpload(file, resumable: resumable)
    }

    /// How much of an upload Google has, from its Range answer (bytes=0-8388607).
    private static func received(_ answer: HTTPURLResponse) -> Int64 {
        guard let last = answer.value(forHTTPHeaderField: "range")?.split(separator: "-").last, let byte = Int64(last) else { return 0 }
        return byte + 1
    }

    private func finishDriveUpload(_ file: CloudMediaUpload, resumable: Bool) async throws {
        transfer?.sent = file.byteCount
        if resumable { ledger.uploads[file.mediaID] = nil; saveLedger() }
        // The file went straight to Google, so the other computers hear about it from this one.
        _ = try? await cloud.call("POST", "/api/w/\(file.workspaceID)/media-stored", body: [:] as JSONRecord)
    }

    private func uploadToCloudflare(_ file: CloudMediaUpload) async throws {
        let base = "/api/w/\(file.workspaceID)/media/\(file.mediaID)"
        // Said outright, because a file can go to Cloudflare while Google Drive is still the storage in use.
        let query = (cloud.settings.deployedVersion ?? CloudServices.bundledVersion) >= 5 ? "?storage=cloudflare" : ""
        let headers = ["content-type": file.mimeType,
                       "x-media-name": file.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""]
        if file.byteCount <= partBytes {
            let body = try await file.chunk(at: 0, length: Int(file.byteCount))
            _ = try await send(try cloudRequest("PUT", base + query, headers: headers), body: body)
            transfer?.sent = file.byteCount
            return
        }
        // Larger files go up in parts, which Cloudflare's free plan needs for anything over 100 MB.
        let started = try await send(try cloudRequest("POST", base + "/uploads" + query, headers: headers), body: Data())
        guard let uploadID = started["upload_id"] as? String,
              let encodedID = uploadID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw StudioError("The cloud services did not start the upload.") }
        do {
            var parts: [JSONRecord] = []
            var offset: Int64 = 0
            while offset < file.byteCount {
                let chunk = try await file.chunk(at: offset, length: Int(min(partBytes, file.byteCount - offset)))
                let part = try await send(try cloudRequest("PUT", base + "/uploads/\(encodedID)/\(parts.count + 1)" + query), body: chunk)
                parts.append(["part_number": parts.count + 1, "etag": part["etag"] as? String ?? ""])
                offset += Int64(chunk.count)
                transfer?.sent = offset
            }
            let body = try JSONSerialization.data(withJSONObject: ["parts": parts])
            _ = try await send(try cloudRequest("POST", base + "/uploads/\(encodedID)/complete" + query, headers: ["content-type": "application/json"]), body: body)
        } catch {
            _ = try? await send(try cloudRequest("DELETE", base + "/uploads/\(encodedID)" + query), body: Data())
            throw error
        }
    }

    // MARK: Downloading

    func download(_ asset: MediaAsset, from workspace: String) async throws {
        guard let file = files.first(where: { $0.workspaceID == workspace && $0.mediaID == asset.id }) else { throw StudioError("\(asset.name) is not in the cloud.") }
        let temporary = try await fetch(file, from: place?.kind ?? .cloudflare)
        try FileManager.default.createDirectory(at: CloudMediaCache.folder, withIntermediateDirectories: true)
        let target = CloudMediaCache.file(id: asset.id, mimeType: asset.mimeType)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    /// Downloads a stored file to a temporary place and checks all of it arrived. The caller moves or deletes it.
    func fetch(_ file: CloudMediaFile, from kind: CloudStorageKind) async throws -> URL {
        transfer = Transfer(mediaID: file.mediaID, name: file.name, upload: false, sent: 0, total: file.byteCount)
        for attempt in 0..<2 {
            let request: URLRequest
            switch kind {
            case .googleDrive:
                guard let id = file.driveID else { throw StudioError("\(file.name) is not in Google Drive.") }
                var get = URLRequest(url: URL(string: Self.driveOrigin + "/drive/v3/files/\(id)?alt=media")!, timeoutInterval: 300)
                get.setValue("Bearer \(try await pass(fresh: attempt == 1))", forHTTPHeaderField: "authorization")
                request = get
            case .cloudflare:
                let query = (cloud.settings.deployedVersion ?? CloudServices.bundledVersion) >= 5 ? "?storage=cloudflare" : ""
                request = try cloudRequest("GET", "/api/w/\(file.workspaceID)/media/\(file.mediaID)" + query)
            }
            let temporary: URL, response: URLResponse
            do { (temporary, response) = try await URLSession.shared.download(for: request) } catch { throw CloudTransferProblem.unreachable }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, kind == .googleDrive, attempt == 0 { continue }
            guard status == 200 else {
                try? FileManager.default.removeItem(at: temporary)
                if status == 429 || status >= 500 { throw CloudTransferProblem.unreachable }
                throw StudioError("\(file.name) could not be downloaded from the cloud.")
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: temporary.path)[.size]) as? NSNumber)?.int64Value ?? 0
            guard size == file.byteCount else {
                try? FileManager.default.removeItem(at: temporary)
                throw StudioError("\(file.name) didn't download completely. Screens tries again on its own.")
            }
            transfer?.sent = file.byteCount
            return temporary
        }
        throw CloudTransferProblem.unreachable
    }
}
