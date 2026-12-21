import Foundation
import Security

/// Secrets such as sign-ins, stream keys and API keys. They are never in the saved library.
///
/// They are kept in the data protection keychain, which knows Screens by its developer team. The older login keychain
/// on Mac remembers the copy of the app that saved each secret, and asks for the Mac's password when another copy reads it.
enum Keychain {
    private static let service = "com.churchpolished.screens"
    /// A check that loads Screens into another program keeps its secrets in memory, away from this Mac's own.
    private static let inMemory = Bundle.main.bundleIdentifier != service || ProcessInfo.processInfo.arguments.contains("--screens-ui-test")
    private static let lock = NSLock()
    private static var memory: [String: String] = [:]

    static func get(_ account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if inMemory { return memory[account] }
        #if os(macOS)
        guard usesDataProtection else { return loginItems(account).lazy.compactMap { read($0).value }.first }
        if let value = read(item(account)).value { return value }
        return copyFromEarlierName(account) ?? moveFromLoginKeychain(account)
        #else
        // Screens on iPad has only ever kept its secrets in the data protection keychain.
        return read(item(account)).value
        #endif
    }

    static func set(_ account: String, _ value: String?) {
        lock.lock()
        defer { lock.unlock() }
        let value = value.flatMap { $0.isEmpty ? nil : $0 }
        if inMemory { memory[account] = value; return }
        #if os(macOS)
        // A new value, or none, also replaces one an earlier version of Screens saved.
        for old in loginItems(account) { SecItemDelete(old as CFDictionary) }
        guard usesDataProtection else {
            if let value { write(value, to: loginItem(account)) }
            return
        }
        // One saved under an earlier name never comes back after this.
        markCopied(account)
        if value == nil { for name in BundleMigration.previousIdentifiers { SecItemDelete(item(account, from: name) as CFDictionary) } }
        #endif
        if let value { write(value, to: item(account)) } else { SecItemDelete(item(account) as CFDictionary) }
    }

    static func has(_ account: String) -> Bool { !(get(account) ?? "").isEmpty }

    /// Which storage is in use, for the command that reports it.
    static var storage: String {
        if inMemory { return "memory" }
        #if os(macOS)
        return usesDataProtection ? "data_protection" : "login_keychain"
        #else
        return "data_protection"
        #endif
    }

    // MARK: Items

    private static func item(_ account: String, from service: String = service) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: true]
    }

    private static func read(_ item: [String: Any]) -> (value: String?, status: OSStatus) {
        var query = item
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        return (status == errSecSuccess ? (found as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil, status)
    }

    @discardableResult
    private static func write(_ value: String, to item: [String: Any]) -> Bool {
        let data = Data(value.utf8)
        // Stays on this computer, and can be read after a restart once someone has logged in.
        var values: [String: Any] = [kSecValueData as String: data]
        if item[kSecUseDataProtectionKeychain as String] as? Bool == true { values[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
        let status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        return SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    #if os(macOS)
    // MARK: The login keychain

    /// A copy built without the developer team's profile, such as a contributor's, can't use the newer keychain.
    private static let usesDataProtection: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil) != nil
    }()

    /// Asks for the login keychain only. Left unsaid, a search covers both, and removing the old copy of a secret would
    /// remove the new one too.
    private static func loginItem(_ account: String, from service: String = service) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: false]
    }

    /// The same secret under every name Screens has had, newest first.
    private static func loginItems(_ account: String) -> [[String: Any]] {
        ([service] + BundleMigration.previousIdentifiers).map { loginItem(account, from: $0) }
    }

    private static let copiedKey = "screens.keychain.copiedToChurchPolished"

    private static func markCopied(_ account: String) {
        let copied = UserDefaults.standard.stringArray(forKey: copiedKey) ?? []
        if !copied.contains(account) { UserDefaults.standard.set(copied + [account], forKey: copiedKey) }
    }

    /// Copies a secret saved under an earlier name, the first time it is read. The old one stays, so an earlier copy of
    /// Screens on this Mac is still signed in.
    private static func copyFromEarlierName(_ account: String) -> String? {
        guard UserDefaults.standard.stringArray(forKey: copiedKey)?.contains(account) != true else { return nil }
        for name in BundleMigration.previousIdentifiers {
            let (found, status) = read(item(account, from: name))
            if let found {
                if write(found, to: item(account)) { markCopied(account) }
                return found
            }
            // The keychain is locked or busy, so this one is tried again next time.
            guard status == errSecItemNotFound || status == errSecMissingEntitlement else { return nil }
        }
        markCopied(account)
        return nil
    }

    /// Moves a secret an earlier version of Screens saved, the first time it is read. macOS may ask for the Mac's
    /// password if a differently signed copy saved it, so a secret it wouldn't give is never asked for again.
    private static func moveFromLoginKeychain(_ account: String) -> String? {
        let key = "screens.keychain.moved"
        var moved = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !moved.contains(account) else { return nil }
        var value: String?
        for old in loginItems(account) {
            let (found, status) = read(old)
            // The keychain is locked or busy, so this one is tried again next time.
            guard [errSecSuccess, errSecItemNotFound, errSecUserCanceled, errSecAuthFailed].contains(status) else { return nil }
            if let found { value = found; break }
        }
        if let value {
            // The old copy goes only once the new one is safely kept.
            guard write(value, to: item(account)), read(item(account)).value == value else { return value }
            for old in loginItems(account) { SecItemDelete(old as CFDictionary) }
        }
        moved.append(account)
        UserDefaults.standard.set(moved, forKey: key)
        return value
    }
    #endif
}
