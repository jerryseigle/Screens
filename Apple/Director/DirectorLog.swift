#if os(macOS)
import AppKit
#endif
import Foundation

/// What Director heard, what it made of it and what it did, so a mistake in a service can be found and put right
/// afterward. The last of it is kept in memory. With Keep a log on, each day is also written to a file on this computer,
/// and it goes nowhere else. Only versions for testing have it (AboutScreens.isForTesting).
@MainActor
final class DirectorLog: ObservableObject {
    static let shared = DirectorLog()

    struct Line {
        enum Kind: String { case service, heard, did, operatorDid = "operator", problem, compared }
        let date: Date
        let kind: Kind
        let text: String
        var record: JSONRecord { ["time": date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)), "kind": kind.rawValue, "text": text] }
    }

    private(set) var lines: [Line] = []
    /// Whether any log has been written on this computer, for the page's button.
    @Published private(set) var hasFiles = false
    private var writes = false
    private var problem: String?
    private static let kept = 10

    private init() { hasFiles = !Self.files.isEmpty }

    static var folder: URL {
        #if os(macOS)
        let home = BundleMigration.libraryFolder(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        #else
        // The Files app shows only this folder.
        let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        let base = ProcessInfo.processInfo.arguments.contains("--screens-ui-test") ? FileManager.default.temporaryDirectory.appendingPathComponent("screens-ui-test") : home
        return base.appendingPathComponent("Director Logs", isDirectory: true)
    }

    /// Named for their day, so the newest is last.
    private static var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func register(in store: StudioStore) {
        guard AboutScreens.isForTesting else { return }
        store.registerNativeTool(name: "get_director_log", description: "Read what Director heard, what it made of it, what it did and what the operator did instead, oldest first, to find out why it got something wrong. It covers this session; keep_log in set_director also writes each day to a file on that computer.",
                                 inputs: CommandField.structure([CommandField("limit", "integer", "How many of the newest lines. Defaults to 100.", required: false, min: 1, max: 1000)]),
                                 outputSchema: CommandField.structure([
                                    CommandField("lines", "array", "Each line's time, kind (service, heard, did, operator, problem, or compared, which is how the sound engines compare) and text.", items: ["type": "object"]),
                                    CommandField("keeps_log", "boolean", "It is also written to a file."), CommandField("has_files", "boolean", "There are logs show_director_logs can show."), CommandField("issue", "string", "Why the file couldn't be written.", required: false)
                                 ]), readOnly: true) { [self, weak store] args in
            var result: JSONRecord = ["lines": lines.suffix((args["limit"] as? NSNumber)?.intValue ?? 100).map(\.record), "keeps_log": store?.showSetup.director.keepsLog ?? false, "has_files": hasFiles]
            result["issue"] = problem
            return result
        }
        store.registerNativeTool(name: "show_director_logs", description: "Show Director's log files in the Finder or the Files app, as the button beside Keep a log does.",
                                 inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { _ in
            guard let newest = Self.files.last else { throw StudioError("There is no log yet. Turn on Keep a log in Settings › Director first.") }
            #if os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([newest])
            #else
            FilesApp.show(newest)
            #endif
            return ["ok": true]
        }
    }

    func add(_ kind: Line.Kind, _ text: String, writing: Bool) {
        let line = Line(date: Date(), kind: kind, text: text)
        lines = Array(lines.suffix(1999)) + [line]
        guard writing else { writes = false; return }
        write(line)
    }

    /// Tenths of a second, because that is how close the engines are.
    static func clock(_ date: Date) -> String { date.formatted(Date.FormatStyle().hour().minute().second().secondFraction(.fractional(1))) }

    private func write(_ line: Line) {
        let day = line.date.formatted(.iso8601.year().month().day()), file = Self.folder.appendingPathComponent("Director \(day).txt")
        let name = switch line.kind { case .service: "SERVICE"; case .heard: "HEARD"; case .did: "DID"; case .operatorDid: "YOU"; case .problem: "PROBLEM"; case .compared: "ENGINES" }
        let text = Self.clock(line.date) + "  " + name.padding(toLength: 8, withPad: " ", startingAt: 0) + line.text + "\n"
        do {
            if !FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try Data().write(to: file)
                for old in Self.files.dropLast(Self.kept) { try? FileManager.default.removeItem(at: old) }
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(((writes ? "" : "\n") + text).utf8))
            writes = true
            problem = nil
            if !hasFiles { hasFiles = true }
        } catch { problem = "The log couldn't be written. \(error.localizedDescription)" }
    }
}
