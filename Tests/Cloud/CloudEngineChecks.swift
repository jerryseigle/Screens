import Foundation
@testable import Screens

/// The Mac's side of Scripts/check-cloud-engine.sh. It runs each request it reads, one JSON object on a line, on a
/// library of its own kept only in memory, and writes the answer. cloud-engine-checks.mjs asks the engine the same.
@main
@MainActor
struct CloudEngineChecks {
    static func main() async throws {
        let store = StudioStore(storageURL: nil)
        let base = WorkspaceRecords.empty(named: "Main", from: store.session)
        try store.applyExternalChange(newLibrary: true) { $0 = base }
        ChangesCommands.register(in: store)
        ScriptureLibrary.registerCommands(in: store)
        SongTextImport.register(in: store)
        ActionCatalog.register(in: store)
        ComputerSetups.known = [.init(id: "HOME", name: "Home Mac"), .init(id: "CHURCH", name: "Church Mac")]
        try Bibles.openForChecks(StudioJSON.decode(BibleFileContents.self, from: JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))))
        let assistant = AssistantSession(store: store, greeted: true)
        while let line = readLine() {
            if line == "records" {
                write(try JSONSerialization.data(withJSONObject: WorkspaceRecords.make(from: store.session)))
            } else if line.hasPrefix("slides ") {
                // How add_scripture_passage divides a passage, without a Bible downloaded to this Mac.
                let passage = try Bibles.text(Bibles.forChecks["kjv"]!).passage(String(line.dropFirst(7)))
                write(try JSONSerialization.data(withJSONObject: ScriptureLibrary.slides(passage, in: store).map { $0.objects.map(\.text) }))
            } else {
                write(await assistant.response(to: Data(line.utf8)) ?? Data("{}".utf8))
            }
        }
    }

    static func write(_ answer: Data) {
        FileHandle.standardOutput.write(answer + Data("\n".utf8))
    }
}
