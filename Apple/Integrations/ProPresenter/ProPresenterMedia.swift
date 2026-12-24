import AVFoundation
import Foundation
import ImageIO

/// The files behind ProPresenter's slides and playlists. In a move they are copied into Screens' own folder, so nothing
/// depends on ProPresenter staying on the computer. ProPresenter's own files are never changed.
final class ProPresenterMedia {
    /// The ProPresenter folder, when the files came from one.
    private let root: URL?
    /// Where copies go. Nil leaves videos where they are, as importing one presentation does.
    private let destination: URL?
    private var places: [String: URL] = [:]
    private var assets: [String: MediaAsset] = [:]
    private(set) var missing: [String] = []
    private(set) var unusable: [String] = []
    /// Files made in this move, so stopping it can take them back.
    private(set) var made: [URL] = []

    /// The folder in the Media bin for files that are in no media playlist.
    static let otherFolder = "ProPresenter media"
    static let playable = MediaFolders.pictures.union(MediaFolders.videos).union(MediaFolders.sounds)

    init(root: URL?, destination: URL?) {
        self.root = root
        self.destination = destination
    }

    /// The file on this computer. A library brought from another computer still finds what is inside its own folder.
    func source(_ file: ProPresenterFiles.MediaFile) -> URL? {
        var candidates: [URL] = []
        if let root, let relative = file.relativePath { candidates.append(root.appendingPathComponent(relative)) }
        candidates.append(URL(fileURLWithPath: file.path))
        if let root {
            let name = (file.path as NSString).lastPathComponent
            candidates.append(root.appendingPathComponent("Media/Assets").appendingPathComponent(name))
            if let theme = file.path.range(of: "/Themes/") { candidates.append(root.appendingPathComponent("Themes/" + file.path[theme.upperBound...])) }
        }
        return candidates.first { FileManager.default.isReadableFile(atPath: $0.path) }
    }

    /// Copies a file into a folder of Screens' media, once. A second folder that has it shares the same copy.
    func place(_ source: URL, in folder: URL) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = places[Self.key(source)]
        if let first, first.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return first }
        let name = source.deletingPathExtension().lastPathComponent, type = source.pathExtension
        var target = folder.appendingPathComponent(source.lastPathComponent), number = 2
        while manager.fileExists(atPath: target.path) {
            // The same file from an earlier move is used again.
            if Self.same(source, target) {
                if first == nil { places[Self.key(source)] = target }
                return target
            }
            target = folder.appendingPathComponent("\(name) \(number)").appendingPathExtension(type)
            number += 1
        }
        if let first { try manager.linkItem(at: first, to: target) }
        else {
            // On one Mac drive this takes no extra space: macOS shares the contents until either file changes.
            try manager.copyItem(at: source, to: target)
            places[Self.key(source)] = target
        }
        made.append(target)
        return target
    }

    private static func same(_ a: URL, _ b: URL) -> Bool {
        func facts(_ url: URL) -> (Int, Int)? {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = values.fileSize, let date = values.contentModificationDate else { return nil }
            return (size, Int(date.timeIntervalSince1970))
        }
        guard let a = facts(a), let b = facts(b) else { return false }
        return a == b
    }

    /// The same file however its path is written.
    static func key(_ file: URL) -> String { file.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping.lowercased() }

    func isPlaced(_ source: URL) -> Bool { places[Self.key(source)] != nil }

    func note(missing name: String) { if !missing.contains(name) { missing.append(name) } }
    func note(unusable name: String) { if !unusable.contains(name) { unusable.append(name) } }

    /// The image or video as a service keeps it: images inside it, videos played from their file.
    func asset(for file: ProPresenterFiles.MediaFile) -> MediaAsset? {
        let name = (file.path as NSString).lastPathComponent
        guard let source = source(file) else { note(missing: name); return nil }
        if let known = assets[Self.key(source)] { return known }
        do {
            let asset: MediaAsset
            if file.kind == .video {
                guard MediaAsset.movieExtensions[source.pathExtension.lowercased()] != nil else { note(unusable: name); return nil }
                let place = try destination.map { try places[Self.key(source)] ?? self.place(source, in: $0.appendingPathComponent(Self.otherFolder)) } ?? source
                asset = try MediaAsset.linked(path: place.path, name: file.name)
            } else {
                asset = try Self.image(source, name: file.name)
            }
            assets[Self.key(source)] = asset
            return asset
        } catch {
            note(unusable: name)
            return nil
        }
    }

    /// An image small enough to keep inside a service: the file itself, or a copy at most 3840 pixels wide.
    private static func image(_ url: URL, name: String) throws -> MediaAsset {
        let types = ["jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png"]
        if let mime = types[url.pathExtension.lowercased()], let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 3 * 1024 * 1024 {
            let data = try Data(contentsOf: url)
            let asset = MediaAsset(id: MediaAsset.identifier(for: data), name: name, mimeType: mime, data: data)
            if (try? asset.validateImage()) != nil { return asset }
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3840]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw StudioError("\(url.lastPathComponent) is not a readable image.")
        }
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let data = ImportCommands.encode(image, png: alpha) else { throw StudioError("\(url.lastPathComponent) could not be converted.") }
        let asset = MediaAsset(id: MediaAsset.identifier(for: data), name: name, mimeType: alpha ? "image/png" : "image/jpeg", data: data)
        try asset.validateImage()
        return asset
    }

    /// Takes back every file this move made.
    func undo() {
        for file in made { try? FileManager.default.removeItem(at: file) }
        // Folders are removed only when they are left empty.
        for folder in Set(made.map { $0.deletingLastPathComponent() }) where (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
        made = []
    }
}
