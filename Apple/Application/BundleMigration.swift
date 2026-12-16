import Foundation

/// Carries a computer's library, preferences and saved keys over from the names Screens had before it became
/// ChurchPolished Screens. This is the only file that knows those names. Nothing old is moved or removed, so an earlier
/// copy of Screens on the same Mac still opens with everything it had.
enum BundleMigration {
    /// The identifiers Screens used before, newest first.
    static let previousIdentifiers = ["com.churchsimply.screens", "church.createit.screens"]
    private static let doneKey = "screens.migratedToChurchPolished"

    /// Runs before anything reads a preference or the library.
    static func run() {
        #if os(macOS)
        guard Bundle.main.bundleIdentifier?.hasPrefix("com.churchpolished.") == true else { return }
        copyPreferences(into: .standard)
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first { copyFolders(in: support) }
        #endif
    }

    #if os(macOS)
    /// Only the newest earlier name counts, because its preferences already hold the ones from before it.
    static func copyPreferences(into defaults: UserDefaults, from identifiers: [String] = previousIdentifiers) {
        guard !defaults.bool(forKey: doneKey) else { return }
        for identifier in identifiers {
            guard let old = UserDefaults(suiteName: identifier)?.persistentDomain(forName: identifier), !old.isEmpty else { continue }
            // Settings saved under the new name win over the old ones.
            for (key, value) in old where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
            break
        }
        defaults.set(true, forKey: doneKey)
    }

    /// The library, and media downloaded from the cloud, as folders in Application Support.
    private static let folders = [(old: "Create It for Church/Screens", new: "ChurchPolished/Screens"),
                                  (old: "ChurchSimply Screens/Cloud Media", new: "ChurchPolished/Cloud Media")]

    /// A copy on the same disk shares its space with the original until either changes, so this is quick and takes no room.
    static func copyFolders(in support: URL) {
        let files = FileManager.default
        for folder in folders {
            let old = support.appendingPathComponent(folder.old, isDirectory: true), new = support.appendingPathComponent(folder.new, isDirectory: true)
            guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { continue }
            // Copied under another name first, so a copy that is cut short is never mistaken for the library.
            let unfinished = new.deletingLastPathComponent().appendingPathComponent(".copying-" + UUID().uuidString, isDirectory: true)
            do {
                try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: old, to: unfinished)
                try files.moveItem(at: unfinished, to: new)
            } catch {
                try? files.removeItem(at: unfinished)
                NSLog("Screens couldn't copy %@ to its new place: %@", folder.old, error.localizedDescription)
            }
        }
    }
    #endif

    /// Where the library is. If it couldn't be copied, such as on a full disk, Screens keeps using the old folder
    /// rather than opening empty, and tries again the next time it opens.
    static func libraryFolder(in support: URL) -> URL {
        let new = support.appendingPathComponent("ChurchPolished/Screens", isDirectory: true)
        #if os(macOS)
        let old = support.appendingPathComponent(folders[0].old, isDirectory: true)
        if !FileManager.default.fileExists(atPath: new.path), FileManager.default.fileExists(atPath: old.path) { return old }
        #endif
        return new
    }
}
