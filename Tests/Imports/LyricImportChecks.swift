import Foundation

@main
struct LyricImportChecks {
    @MainActor static func main() throws {
        let store = StudioStore(storageURL: nil)
        let text = """
        Example hymn

        Verse 1
        Morning lights the sky
        We lift our voices high

        Chorus
        Sing together

        CCLI Song # 123456
        A Writer | B Writer
        © Example Publisher
        CCLI License # 7890
        """
        let before = store.service
        let proposed = try unwrap(store.perform("preview_lyrics_text", ["text": text, "include_credits_slide": true])["item"])
        let draft = try StudioJSON.decode(ServiceItem.self, from: proposed)
        precondition(draft.slides.map(\.label) == ["Verse 1", "Chorus", "Credits"])
        precondition(draft.songCredits?.licenseNumber == "7890" && draft.slides.last?.text.contains("CCLI Song # 123456") == true)
        precondition(store.service == before && !store.canUndo)
        let added = try store.perform("import_lyrics_text", ["text": text.replacingOccurrences(of: "\n", with: "\r\n")])
        let item = try unwrap(store.selectedItem)
        precondition(added["item_id"] as? String == item.id)
        precondition(item.slides.map(\.label) == ["Verse 1", "Chorus"])
        precondition(item.songCredits?.authors == ["A Writer", "B Writer"])
        precondition(item.songCredits?.ccliNumber == "123456")
        precondition(item.songCredits?.licenseNumber == "7890")
        precondition(item.songCredits?.sourceFooter?.contains("Example Publisher") == true)
        precondition(store.outputs.allSatisfy { $0.live == nil })
        let document = try unwrap(store.perform("export_service")["document"] as? [String: Any])
        let reopened = StudioStore(storageURL: nil)
        _ = try reopened.perform("import_service", ["document": document])
        precondition(reopened.service == store.service)
        _ = try store.perform("undo")
        precondition(store.service == before)
        do {
            _ = try store.perform("import_lyrics_text", ["text": "Only a title"])
            fatalError("A lyric sheet without any lyrics was imported.")
        } catch is StudioError {}
        Swift.print("Lyric import, credits, work and license IDs, portability and undo verified.")
    }

    static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw StudioError("Expected a test value.") }
        return value
    }
}
