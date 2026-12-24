import CryptoKit
import Foundation
import Security

/// Keeps the key that signs updates in the data protection keychain, which knows this helper by its developer team and
/// never asks for the Mac's password, and hands it to Sparkle's sign_update through a pipe, never a file or an argument.
/// Sparkle's own tools keep the key in the older login keychain, where macOS asks each time another tool reads it.
/// Built and run by Scripts/update-signer.sh. Its keychain group is its own, so Screens can't read the key.
@main
enum UpdateSigner {
    static let group = "AUHDQD4C7U.com.churchpolished.update-signing"
    static let usage = "usage: UpdateSigner <key name> save < key | public | forget-test | sign <sign_update> <its arguments>"

    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.count >= 2 else { stop(usage) }
        let name = arguments[0]
        switch arguments[1] {
        case "save":
            guard let text = readLine(), let seed = Data(base64Encoded: text), seed.count == 32 else { stop("That isn't a signing key.") }
            // Never replaces a key: copies of Screens accept only the one they were built with.
            if let saved = read(name) {
                guard saved == seed else { stop("A different key is already saved as \(name).") }
            } else {
                var item = item(name)
                item[kSecValueData as String] = seed
                item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
                item[kSecAttrLabel as String] = "Key for signing Screens updates"
                check(SecItemAdd(item as CFDictionary, nil), "save the key")
            }
            print(publicKey(key(name)))
        case "public":
            print(publicKey(key(name)))
        case "forget-test":
            guard name.hasPrefix("test-") else { stop("Only a test key can be removed here.") }
            check(SecItemDelete(item(name) as CFDictionary), "remove the key")
        case "sign" where arguments.count >= 4:
            exit(sign(with: arguments[2], Array(arguments.dropFirst(3)), key(name)))
        default:
            stop(usage)
        }
    }

    private static func sign(with tool: String, _ arguments: [String], _ key: Data) -> Int32 {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["--ed-key-file", "-"] + arguments
        process.standardInput = pipe
        do {
            try process.run()
            try pipe.fileHandleForWriting.write(contentsOf: Data((key.base64EncodedString() + "\n").utf8))
            try pipe.fileHandleForWriting.close()
        } catch { stop(error.localizedDescription) }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static func item(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.churchpolished.update-signing", kSecAttrAccount as String: name,
         kSecAttrAccessGroup as String: group, kSecUseDataProtectionKeychain as String: true]
    }

    private static func read(_ name: String) -> Data? {
        var query = item(name)
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        check(status, "read the key")
        return found as? Data
    }

    private static func key(_ name: String) -> Data { read(name) ?? { stop("No key is saved as \(name) on this Mac.") }() }

    private static func publicKey(_ seed: Data) -> String {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else { stop("The saved key is damaged.") }
        return key.publicKey.rawRepresentation.base64EncodedString()
    }

    private static func check(_ status: OSStatus, _ action: String) {
        guard status != errSecSuccess else { return }
        stop("Couldn't \(action): \(SecCopyErrorMessageString(status, nil) as String? ?? String(status))")
    }

    private static func stop(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}
