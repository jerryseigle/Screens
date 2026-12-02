import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Bringing songs and slides over from other apps: ProPresenter 7 and 6 presentations and libraries, Keynote,
/// OpenLyrics, ChordPro, plain text and SongSelect lyrics, and pictures, PDFs and zip files (a Canva download)
/// as slides. Imports go into the open service or straight into the library.
@MainActor
enum ImportCommands {
    static let songExtensions: Set<String> = ["pro", "pro6", "key", "xml", "chordpro", "cho", "crd", "chopro", "txt", "usr"]
    static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif", "bmp", "webp"]

    static func register(in store: StudioStore) {
        let destination = CommandField("destination", "string", "service adds the presentations to the open service; library saves them for reuse. Defaults to service.", required: false, choices: ["service", "library"])
        let result = CommandField.structure([
            CommandField("imported", "array", "Presentations made, with their IDs.", items: ["type": "object"]),
            CommandField("skipped", "array", "Files that could not be read, and why.", items: ["type": "object"])
        ])
        store.registerNativeAsyncTool(name: "import_files", description: "Import songs and presentations from files or folders: ProPresenter 7 (.pro) and 6 (.pro6), Keynote (.key), OpenLyrics (.xml), ChordPro (.cho, .chordpro, .crd, or a .pro that is text), SongSelect and plain-text lyrics (.txt, .usr). Song sections, arrangements, notes, chords and credits come along when the file has them. A folder imports every file in it, such as a ProPresenter library.",
                                      inputs: CommandField.structure([
                                        CommandField("paths", "array", "Full paths of files or folders.", items: ["type": "string"]), destination,
                                        CommandField("section", "string", "Service section for presentations added to the service. Defaults to the last section.", required: false),
                                        CommandField("lines_per_slide", "integer", "Lines on each slide for ChordPro and plain lyrics. Defaults to 2.", required: false, min: 1, max: 8)
                                      ]), outputSchema: result) { args in
            try await importFiles(args, store: store)
        }
        store.registerNativeAsyncTool(name: "import_propresenter_library", description: "Import every presentation in a ProPresenter library folder into the Screens library. Without a path, looks in Documents › ProPresenter › Libraries.",
                                      inputs: CommandField.structure([CommandField("path", "string", "Library folder. Omit for ProPresenter's usual place.", required: false)]),
                                      outputSchema: result) { args in
            let path = (args["path"] as? String).map { ($0 as NSString).expandingTildeInPath }
                ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ProPresenter/Libraries").path
            guard FileManager.default.fileExists(atPath: path) else { throw StudioError("No ProPresenter library was found at \(path). Give the folder's path.") }
            return try await importFiles(["paths": [path], "destination": "library"], store: store)
        }
        store.registerNativeTool(name: "import_chordpro_text", description: "Make a song from ChordPro text: directives for the title, key and sections, and chords in brackets before the syllables they land on. Each slide keeps its chords for the stage chord chart.",
                                 inputs: CommandField.structure([CommandField("text", "string", "ChordPro text."), CommandField("title", "string", "Title if the text has none.", required: false),
                                                                 destination, CommandField("lines_per_slide", "integer", "Lines on each slide. Defaults to 2.", required: false, min: 1, max: 8)]),
                                 outputSchema: result) { args in
            let song = SongFormats.chordPro(args["text"] as? String ?? "", title: args["title"] as? String ?? "Song", linesPerSlide: (args["lines_per_slide"] as? NSNumber)?.intValue ?? 2)
            guard !song.slides.isEmpty else { throw StudioError("The text has no lyrics.") }
            return ["imported": [try add(song, to: args["destination"] as? String ?? "service", section: nil, store: store)], "skipped": []]
        }
        store.registerNativeAsyncTool(name: "import_pictures_as_slides", description: "Make one presentation from pictures: picture files, a folder of them, a zip file (such as a Canva download of a multi-page design) or a PDF, one slide per picture or page in name order. Each picture fills its slide.",
                                      inputs: CommandField.structure([CommandField("paths", "array", "Full paths of pictures, folders, zip files or PDFs.", items: ["type": "string"]),
                                                                      CommandField("title", "string", "Presentation name. Defaults to the first file's name.", required: false),
                                                                      CommandField("fit", "string", "fit shows each whole picture; fill covers the slide. Defaults to fit.", required: false, choices: ["fit", "fill"]),
                                                                      destination]),
                                      outputSchema: CommandField.structure([CommandField("item_id", "string", "The new presentation, when added to the service.", required: false),
                                                                            CommandField("slides", "integer", "Slides made.")])) { args in
            try await importPictures(args, store: store)
        }
    }

    // MARK: Songs and presentations

    private static func importFiles(_ args: JSONRecord, store: StudioStore) async throws -> JSONRecord {
        let destination = args["destination"] as? String ?? "service"
        let lines = (args["lines_per_slide"] as? NSNumber)?.intValue ?? 2
        var files: [URL] = []
        for path in (args["paths"] as? [String] ?? []).map({ ($0 as NSString).expandingTildeInPath }) {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { continue }
            let url = URL(fileURLWithPath: path)
            if directory.boolValue, url.pathExtension.lowercased() != "key" {
                let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let file = walker?.nextObject() as? URL { if songExtensions.contains(file.pathExtension.lowercased()) { files.append(file) } }
            } else { files.append(url) }
        }
        guard !files.isEmpty else { throw StudioError("No song or presentation files were found at those paths.") }
        var imported: [JSONRecord] = [], skipped: [JSONRecord] = []
        for file in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            do {
                let title = file.deletingPathExtension().lastPathComponent
                let ext = file.pathExtension.lowercased()
                if ext == "txt" || ext == "usr" {
                    let text = try String(contentsOf: file, encoding: .utf8)
                    if text.contains("{title") || text.contains("{t:") || text.range(of: #"\[[A-G][#b]?m?\d?\]"#, options: .regularExpression) != nil {
                        imported.append(try add(SongFormats.chordPro(text, title: title, linesPerSlide: lines), to: destination, section: args["section"] as? String, store: store))
                    } else {
                        let result = try store.perform("import_lyrics_text", ["text": text])
                        if destination == "library", let id = result["item_id"] as? String { _ = try store.perform("save_library_presentation", ["item_id": id]) }
                        imported.append(["title": title, "item_id": result["item_id"] ?? ""])
                    }
                    continue
                }
                let data = ext == "key" ? Data() : try Data(contentsOf: file)
                let song: ImportedPresentation
                switch ext {
                case "pro6": song = try SongFormats.proPresenter6(data, title: title)
                case "key": song = try SongFormats.keynote(file)
                case "xml": song = try SongFormats.openLyrics(data, title: title)
                case "pro":
                    // A .pro file is either a ProPresenter 7 presentation or a ChordPro chart saved as text.
                    if let text = String(data: data, encoding: .utf8), text.contains("{") || text.contains("[") { song = SongFormats.chordPro(text, title: title, linesPerSlide: lines) }
                    else { song = try SongFormats.proPresenter7(data, title: title) }
                default: song = SongFormats.chordPro(String(decoding: data, as: UTF8.self), title: title, linesPerSlide: lines)
                }
                guard !song.slides.isEmpty else { throw StudioError("No slides were found.") }
                imported.append(try add(song, to: destination, section: args["section"] as? String, store: store))
            } catch {
                skipped.append(["file": file.lastPathComponent, "reason": error.localizedDescription])
            }
            await Task.yield()
        }
        ShowAutomation.shared.log("import", "Imported \(imported.count) presentations" + (skipped.isEmpty ? "." : ", skipped \(skipped.count)."), ok: skipped.isEmpty)
        return ["imported": imported, "skipped": skipped]
    }

    @discardableResult
    static func add(_ song: ImportedPresentation, to destination: String, section: String?, store: StudioStore) throws -> JSONRecord {
        let item = song.item(section: section ?? store.service.items.last?.section ?? (song.kind == .song ? "Worship" : "Service"))
        if destination == "library" {
            let result = try store.perform("add_library_presentation", ["item": item])
            return ["title": song.title, "presentation_id": result["presentation_id"] ?? "", "slides": song.slides.count]
        }
        try store.perform("add_presentation", ["item": item])
        return ["title": song.title, "item_id": item["id"] ?? "", "slides": song.slides.count]
    }

    // MARK: Pictures

    private static func importPictures(_ args: JSONRecord, store: StudioStore) async throws -> JSONRecord {
        var pages: [(name: String, data: Data, mime: String)] = []
        for path in (args["paths"] as? [String] ?? []).map({ ($0 as NSString).expandingTildeInPath }) {
            let url = URL(fileURLWithPath: path)
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { continue }
            if directory.boolValue || url.pathExtension.lowercased() == "zip" {
                let folder = try FileFormats.unpack(url)
                let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                var found: [URL] = []
                while let file = walker?.nextObject() as? URL {
                    if pictureExtensions.contains(file.pathExtension.lowercased()) || file.pathExtension.lowercased() == "pdf", !file.path.contains("__MACOSX") { found.append(file) }
                }
                for file in found.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) { pages += try await pictures(from: file) }
            } else {
                pages += try await pictures(from: url)
            }
        }
        guard !pages.isEmpty else { throw StudioError("No pictures or PDF pages were found at those paths.") }
        let title = args["title"] as? String ?? (args["paths"] as? [String])?.first.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "Pictures"
        let scaling = args["fit"] as? String == "fill" ? "fill" : "fit"
        var slides: [JSONRecord] = []
        for page in pages {
            let media = try store.perform("import_media", ["name": page.name, "mime_type": page.mime, "data": page.data.base64EncodedString()])
            guard let id = media["media_id"] as? String else { continue }
            slides.append(["id": UUID().uuidString, "label": page.name, "theme": "ink", "triggersTheme": false,
                           "objects": [["id": UUID().uuidString, "text": "", "x": 0.5, "y": 0.5, "z": 0, "color": "#FFFFFF", "font_size": 72, "animation": "none", "duration": 0.5,
                                        "kind": "image", "media_id": id, "width": 1.0, "height": 1.0, "style": ["media_scaling": scaling]]]])
        }
        let item: JSONRecord = ["id": UUID().uuidString, "title": title, "section": store.service.items.last?.section ?? "Service", "kind": "message", "slides": slides]
        try store.perform("add_presentation", ["item": item])
        if args["destination"] as? String == "library" {
            _ = try store.perform("save_library_presentation", ["item_id": item["id"] as! String])
        }
        return ["item_id": item["id"] as! String, "slides": slides.count]
    }

    /// Picture files as JPEG or PNG at most 3840 pixels wide, and each PDF page drawn at 1920 pixels.
    private static func pictures(from url: URL) async throws -> [(name: String, data: Data, mime: String)] {
        let name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "pdf" {
            guard let document = CGPDFDocument(url as CFURL) else { throw StudioError("\(url.lastPathComponent) is not a readable PDF.") }
            var pages: [(String, Data, String)] = []
            for number in 1...max(1, document.numberOfPages) {
                guard let page = document.page(at: number) else { continue }
                let box = page.getBoxRect(.cropBox)
                let scale = 1920 / max(1, box.width)
                let width = Int(box.width * scale), height = Int(box.height * scale)
                guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -box.minX, y: -box.minY)
                context.drawPDFPage(page)
                if let image = context.makeImage(), let data = encode(image, png: false) { pages.append(("\(name) page \(number)", data, "image/jpeg")) }
                await Task.yield()
            }
            return pages
        }
        guard pictureExtensions.contains(url.pathExtension.lowercased()), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3840]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw StudioError("\(url.lastPathComponent) is not a readable picture.") }
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let data = encode(image, png: alpha) else { throw StudioError("\(url.lastPathComponent) could not be converted.") }
        return [(name, data, alpha ? "image/png" : "image/jpeg")]
    }

    static func encode(_ image: CGImage, png: Bool) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, png ? nil : [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
