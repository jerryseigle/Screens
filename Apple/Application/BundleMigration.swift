import Foundation
import Security

/// Carries preferences and saved keys over from the app's earlier bundle identifier, once, so renaming the app to
/// ChurchSimply Screens keeps each operator's settings. The library itself lives in a folder that did not change.
enum BundleMigration {
    /// The identifier the app used before it was renamed. Its preferences file and Keychain items stay in place, unused.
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

    /// Reads a secret saved under the earlier identifier, for `Keychain` to move across the first time it is asked for.
    static func previousSecret(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: previousIdentifier,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
