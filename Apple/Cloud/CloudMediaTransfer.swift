import Foundation

/// One file to send, from the library, a place on this Mac or a downloaded copy.
struct CloudMediaUpload {
    enum Source { case data(Data), file(URL) }
    var mediaID: String
    var name: String
    var mimeType: String
    var byteCount: Int64
    var source: Source

    init(_ asset: MediaAsset) {
        mediaID = asset.id
        name = asset.name
        mimeType = asset.mimeType
        let linked = asset.path.map { URL(fileURLWithPath: $0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        if asset.data.isEmpty, let file = linked ?? asset.cloudCopy {
            source = .file(file)
            byteCount = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.int64Value ?? 0
        } else {
            source = .data(asset.data)
            byteCount = Int64(asset.data.count)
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

extension CloudMedia {
    private func send(_ request: URLRequest, body: Data = Data()) async throws -> JSONRecord {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.upload(for: request, from: body) } catch { throw CloudError.unreachable }
        return try account.read(data, response, to: request) as? JSONRecord ?? [:]
    }

    /// Sends a file whole, or in parts when it is large.
    func upload(_ file: CloudMediaUpload, in workspace: String) async throws {
        guard file.byteCount > 0 else { throw StudioError("\(file.name) is empty, so it wasn't uploaded.") }
        transfer = Transfer(mediaID: file.mediaID, name: file.name, upload: true, sent: 0, total: file.byteCount)
        let path = "w/\(workspace)/media/\(file.mediaID)"
        let headers = ["content-type": file.mimeType, "x-media-size": String(file.byteCount),
                       "x-media-name": file.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""]
        if file.byteCount <= partBytes {
            let body = try await file.chunk(at: 0, length: Int(file.byteCount))
            _ = try await send(try account.request("PUT", path, headers: headers), body: body)
            transfer?.sent = file.byteCount
            return
        }
        let started = try await send(try account.request("POST", path + "/uploads", headers: headers))
        guard let upload = (started["upload_id"] as? String)?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw CloudError.unreachable }
        do {
            var parts: [JSONRecord] = []
            var offset: Int64 = 0
            while offset < file.byteCount {
                let chunk = try await file.chunk(at: offset, length: Int(min(partBytes, file.byteCount - offset)))
                let part = try await send(try account.request("PUT", path + "/uploads/\(upload)/\(parts.count + 1)"), body: chunk)
                parts.append(["part_number": parts.count + 1, "etag": part["etag"] as? String ?? ""])
                offset += Int64(chunk.count)
                transfer?.sent = offset
            }
            _ = try await send(try account.request("POST", path + "/uploads/\(upload)/complete", headers: headers), body: try JSONSerialization.data(withJSONObject: ["parts": parts]))
        } catch {
            if let stop = try? account.request("DELETE", path + "/uploads/\(upload)") { _ = try? await send(stop) }
            throw error
        }
    }

    /// Downloads a stored file, checks all of it arrived, and keeps it with the other downloaded copies.
    func download(_ file: CloudMediaFile, from workspace: String) async throws {
        transfer = Transfer(mediaID: file.id, name: file.name, upload: false, sent: 0, total: file.byteCount)
        let request = try account.request("GET", "w/\(workspace)/media/\(file.id)")
        let temporary: URL, response: URLResponse
        do { (temporary, response) = try await URLSession.shared.download(for: request) } catch { throw CloudError.unreachable }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            _ = try account.read((try? Data(contentsOf: temporary)) ?? Data(), response, to: request)
            throw CloudError.unreachable
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: temporary.path)[.size]) as? NSNumber)?.int64Value ?? 0
        guard size == file.byteCount else { throw StudioError("\(file.name) didn't download completely. Screens tries again by itself.") }
        try FileManager.default.createDirectory(at: CloudMediaCache.folder, withIntermediateDirectories: true)
        let target = CloudMediaCache.file(id: file.id, mimeType: file.mimeType)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temporary, to: target)
        MediaArrivals.shared.count += 1
        transfer?.sent = file.byteCount
    }
}
