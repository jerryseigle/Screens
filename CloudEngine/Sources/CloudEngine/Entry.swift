import Foundation

// How Screens Cloud calls this: it asks for room, writes a request there as JSON, and reads the answer the same way.

private var studio: CloudStudio?
private var answerBytes: [UInt8] = []

@_expose(wasm, "room")
@_cdecl("room")
func room(_ count: Int32) -> UnsafeMutableRawPointer { .allocate(byteCount: Int(max(count, 1)), alignment: 8) }

/// Answers the request of `count` bytes in `room`, which it frees. The answer stays until the next one.
@_expose(wasm, "ask")
@_cdecl("ask")
func ask(_ request: UnsafeMutableRawPointer, _ count: Int32) -> Int32 {
    let data = Data(bytes: request, count: Int(count))
    request.deallocate()
    let answer: JSONRecord = MainActor.assumeIsolated {
        do { return try handle(JSONSerialization.jsonObject(with: data) as? JSONRecord ?? [:]) } catch { return ["error": error.localizedDescription] }
    }
    answerBytes = [UInt8]((try? JSONSerialization.data(withJSONObject: answer)) ?? Data())
    return Int32(answerBytes.count)
}

@_expose(wasm, "answer")
@_cdecl("answer")
func answer() -> UnsafePointer<UInt8>? { answerBytes.withUnsafeBufferPointer(\.baseAddress) }

@MainActor
private func handle(_ message: JSONRecord) throws -> JSONRecord {
    switch message["do"] as? String {
    case "open":
        let records = message["records"] as? [String: String] ?? [:]
        let opened = try CloudStudio(name: message["name"] as? String ?? "", records: records)
        studio = opened
        return ["changes": try opened.firstChanges()]
    case "history":
        try opened().restoreHistory(message["steps"] as? [JSONRecord] ?? [])
    case "take":
        var changes: [String: String?] = [:]
        for (key, value) in message["records"] as? JSONRecord ?? [:] { changes.updateValue(value as? String, forKey: key) }
        try opened().take(changes)
    case "bibles":
        BibleLibrary.shared.entries = (message["bibles"] as? [JSONRecord] ?? []).map { bible in
            BibleTranslation(id: bible["id"] as? String ?? "", name: bible["name"] as? String ?? "", abbreviation: bible["abbreviation"] as? String ?? "",
                             copyright: bible["copyright"] as? String ?? "")
        }
        return ["needed": try opened().bibles(for: message["request"] as? String ?? "")]
    case "computers":
        ComputerSetups.known = (message["computers"] as? [JSONRecord] ?? []).map { .init(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "") }
    case "bible":
        try Bibles.openForChecks(StudioJSON.decode(BibleFileContents.self, from: message["file"] ?? [:]))
    case "ask":
        return try opened().answer(message["request"] as? String ?? "", room: (message["room"] as? NSNumber)?.intValue ?? 0)
    case "tools":
        return ["tools": try (studio ?? CloudStudio(name: "Screens", records: [:])).tools]
    default: throw StudioError("Unknown request.")
    }
    return [:]
}

@MainActor
private func opened() throws -> CloudStudio {
    guard let studio else { throw StudioError("Open a workspace first.") }
    return studio
}
