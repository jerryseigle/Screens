import Foundation

// What the commands ask of the rest of the app, as it is in the cloud.

/// Media files are in cloud storage, never beside the commands, so nothing is found here. The records say only which
/// media is used where.
enum CloudMediaCache {
    static func cachedFile(id: String, mimeType: String) -> URL? { nil }
    static func embeddableData(id: String, mimeType: String) -> Data? { nil }
}

/// Only a computer has a library from before the name changed.
enum BundleMigration {
    static func libraryFolder(in support: URL) -> URL { support }
}

extension Data.WritingOptions {
    /// Nothing else reads the temporary files here, so a plain write does.
    static var atomic: Data.WritingOptions { [] }
}

// Telling true and false from 1 and 0 in JSON, which Core Foundation does on a computer.
typealias CFTypeRef = AnyObject
typealias CFTypeID = Int
func CFBooleanGetTypeID() -> CFTypeID { 1 }
func CFGetTypeID(_ value: CFTypeRef) -> CFTypeID {
    // A number made from true or false says it is a "c", as JSON's are. JSON never makes the other kind of "c".
    guard let number = value as? NSNumber else { return 0 }
    return number.objCType.pointee == CChar(UInt8(ascii: "c")) ? 1 : 0
}

/// The Bibles the organization may read here. Their words come from Screens Cloud when a command reads one.
@MainActor
final class BibleLibrary {
    static let shared = BibleLibrary()
    var entries: [BibleTranslation] = []
    var usable: [BibleTranslation] { entries }
    func translation(_ id: String) -> BibleTranslation? { entries.first { $0.id == id } }
    func inUse(_ id: String) -> BibleTranslation? { translation(id) ?? entries.first }
    func openDownload(_ id: String) throws -> BibleFileContents { throw StudioError("That Bible couldn't be read just now. Try again.") }
}
