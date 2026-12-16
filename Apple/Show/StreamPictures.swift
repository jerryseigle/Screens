import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The pictures viewers see before they press play, kept beside the library so the same one can be used every week. Each
/// is made the size YouTube shows, and the original file is left alone.
enum StreamPictures {
    static let size = 1280

    static var folder: URL {
        let base = ProcessInfo.processInfo.arguments.contains("--screens-ui-test") ? FileManager.default.temporaryDirectory
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ChurchPolished Screens Streams", isDirectory: true)
    }

    /// Where a saved picture is, or nil when it was made on another computer.
    static func file(_ name: String?) -> URL? {
        guard let name, !name.isEmpty, !name.contains("/") else { return nil }
        let file = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Copies an image in as a JPEG and returns the name it is kept under.
    static func add(_ path: String) throws -> String {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: (path as NSString).expandingTildeInPath) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw StudioError("Choose an image file, such as a JPEG or PNG.") }
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw StudioError("That image could not be read.") }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw StudioError("That image could not be read.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".jpg"
        try (data as Data).write(to: folder.appendingPathComponent(name), options: .atomic)
        return name
    }
}
