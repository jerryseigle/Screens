import Foundation

/// Run: xcrun swiftc -parse-as-library Apple/Application/BundleMigration.swift Tests/Core/BundleMigrationChecks.swift -o /tmp/migration-checks && /tmp/migration-checks
/// Verifies that a computer's library and preferences come over from the earlier names once, that nothing old changes,
/// and that a library already under the new name is never replaced. It uses a temporary folder and made-up preferences.
@main
enum BundleMigrationChecks {
    static func check(_ passed: Bool, _ what: String) { if !passed { print("Failed: \(what)"); exit(1) } }

    static func main() throws {
        let files = FileManager.default
        let support = files.temporaryDirectory.appendingPathComponent("screens-migration-" + UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: support) }
        let old = support.appendingPathComponent("Create It for Church/Screens"), new = support.appendingPathComponent("ChurchPolished/Screens")
        check(BundleMigration.libraryFolder(in: support) == new.standardizedFileURL || BundleMigration.libraryFolder(in: support).path == new.path, "a new computer uses the new folder")

        try files.createDirectory(at: old.appendingPathComponent("session-v1 Workspaces"), withIntermediateDirectories: true)
        try Data("songs".utf8).write(to: old.appendingPathComponent("session-v1.json"))
        try Data("cloud".utf8).write(to: old.appendingPathComponent("session-v1 Workspaces/a.json"))
        check(BundleMigration.libraryFolder(in: support).path == old.path, "the old library is used until it has been copied")

        BundleMigration.copyFolders(in: support)
        check(BundleMigration.libraryFolder(in: support).path == new.path, "the copied library is used")
        check(try String(contentsOf: new.appendingPathComponent("session-v1.json"), encoding: .utf8) == "songs", "the library came over")
        check(try String(contentsOf: new.appendingPathComponent("session-v1 Workspaces/a.json"), encoding: .utf8) == "cloud", "workspaces came over")
        check(try String(contentsOf: old.appendingPathComponent("session-v1.json"), encoding: .utf8) == "songs", "the old library is still there")
        check(try files.contentsOfDirectory(atPath: support.appendingPathComponent("ChurchPolished").path) == ["Screens"], "nothing unfinished is left")

        try Data("newer".utf8).write(to: new.appendingPathComponent("session-v1.json"))
        BundleMigration.copyFolders(in: support)
        check(try String(contentsOf: new.appendingPathComponent("session-v1.json"), encoding: .utf8) == "newer", "newer work is never replaced")

        let run = UUID().uuidString, names = ["newest", "oldest", "current"].map { "screens.migration-check.\($0).\(run)" }
        defer { for name in names { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) } }
        UserDefaults(suiteName: names[0])!.set("yes", forKey: "kept")
        UserDefaults(suiteName: names[0])!.set("old", forKey: "changed")
        UserDefaults(suiteName: names[1])!.set("no", forKey: "removed")
        let current = UserDefaults(suiteName: names[2])!
        current.set("new", forKey: "changed")
        BundleMigration.copyPreferences(into: current, from: Array(names.prefix(2)))
        check(current.string(forKey: "kept") == "yes", "preferences came over")
        check(current.string(forKey: "changed") == "new", "a newer preference wins")
        check(current.string(forKey: "removed") == nil, "only the newest earlier name is read")
        current.removeObject(forKey: "kept")
        BundleMigration.copyPreferences(into: current, from: Array(names.prefix(2)))
        check(current.string(forKey: "kept") == nil, "preferences come over once")
        print("Verified carrying the library and preferences over from the earlier names once, leaving the originals alone.")
    }
}
