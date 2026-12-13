import Foundation

/// Carries preferences over from the app's earlier bundle identifier, once, so renaming the app to ChurchSimply Screens
/// keeps each operator's settings. `Keychain` moves saved keys, and the library's folder did not change.
enum BundleMigration {
    /// The identifier the app used before it was renamed. Its preferences file stays in place, unused.
    static let previousIdentifier = ["church", "createit", "screens"].joined(separator: ".")
    private static let doneKey = "screens.migratedFromPreviousIdentifier"

    static func run() {
        #if os(macOS)
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey), Bundle.main.bundleIdentifier != previousIdentifier else { return }
        if let old = UserDefaults(suiteName: previousIdentifier)?.persistentDomain(forName: previousIdentifier) {
            // Settings saved under the new identifier win over the old ones.
            for (key, value) in old where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: doneKey)
        #endif
    }
}
