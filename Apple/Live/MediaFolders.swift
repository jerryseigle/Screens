import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Pictures, videos and sounds in folders on this Mac, shown in place: new files appear without importing, and a
/// file joins the service only when it is used.
@MainActor
enum MediaFolders {
    nonisolated static let pictures: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif"]
    nonisolated static let videos: Set<String> = ["mp4", "mov", "m4v"]
    nonisolated static let sounds: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf"]

    nonisolated static func files(in folder: MediaFolder, query: String = "") -> [URL] {
        let root = URL(fileURLWithPath: folder.path)
        var result: [URL] = []
        let options: FileManager.DirectoryEnumerationOptions = folder.includesSubfolders ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: options)
        while let url = walker?.nextObject() as? URL, result.count < 2000 {
            let ext = url.pathExtension.lowercased()
            guard pictures.contains(ext) || videos.contains(ext) || sounds.contains(ext) else { continue }
            if query.isEmpty || url.lastPathComponent.localizedCaseInsensitiveContains(query) { result.append(url) }
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    nonisolated static func kind(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        return pictures.contains(ext) ? "picture" : videos.contains(ext) ? "video" : "sound"
    }

    /// Folder files already brought into this service's media, so using a file again reuses it.
    private static let importedKey = "studio.media_folders.imported"

    static func existingMediaID(for url: URL, in store: StudioStore) -> String? {
        if let linked = store.service.media.first(where: { $0.path == url.path }) { return linked.id }
        let saved = ScreensPreferences.current.dictionary(forKey: importedKey) as? [String: String] ?? [:]
        guard let id = saved[store.service.id + "|" + url.path], store.service.media.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// Brings a picture or video from a folder into the service's media, once.
    static func importFile(_ url: URL, store: StudioStore) throws -> String {
        if let id = existingMediaID(for: url, in: store) { return id }
        guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("That file is not on this Mac.") }
        let name = url.deletingPathExtension().lastPathComponent
        let media: JSONRecord
        switch kind(url) {
        case "video":
            // Folder videos play from the folder at any size; the service only remembers where they are.
            media = try store.perform("link_media", ["path": url.path, "name": name])
        case "picture":
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3840] as CFDictionary),
                  let data = ImportCommands.encode(image, png: false) else { throw StudioError("That picture could not be read.") }
            media = try store.perform("import_media", ["name": name, "mime_type": "image/jpeg", "data": data.base64EncodedString()])
        default:
            throw StudioError("Sounds join the music library. Use use_folder_media.")
        }
        guard let id = media["media_id"] as? String else { throw StudioError("That file could not be added.") }
        var saved = ScreensPreferences.current.dictionary(forKey: importedKey) as? [String: String] ?? [:]
        saved[store.service.id + "|" + url.path] = id
        ScreensPreferences.current.set(saved, forKey: importedKey)
        return id
    }

    /// Copies linked videos into the library's Videos folder off the main thread, then points them at the copies.
    static func collect(_ assets: [MediaAsset], store: StudioStore) async throws -> Int {
        var copied = 0
        for asset in assets {
            guard let path = asset.path, FileManager.default.fileExists(atPath: path) else { continue }
            let target = try await Task.detached(priority: .userInitiated) { try DeskMediaFiles.keep(URL(fileURLWithPath: path)) }.value
            try store.perform("relink_media", ["media_id": asset.id, "path": target.path])
            copied += 1
        }
        return copied
    }

    static func register(in store: StudioStore) {
        store.registerNativeAsyncTool(name: "collect_media", description: "Copy linked videos into the Screens library's Videos folder and point the service at the copies, so they cannot go missing with a drive or a cloud folder. Without all, only videos kept in Downloads, the desktop, a drive or a cloud folder are copied. The originals stay where they are.",
                                      inputs: CommandField.structure([CommandField("all", "boolean", "Copy every linked video, such as before taking the library to another Mac.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("copied", "integer", "Videos copied.")])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let videos = LibraryPaths.videos.path
            let risky = ["/Downloads/", "/Desktop/", "/Volumes/", "/Library/Mobile Documents/", "/CloudStorage/"]
            let chosen = store.service.media.filter { asset in
                guard let path = asset.path, !path.hasPrefix(videos) else { return false }
                return args["all"] as? Bool == true || risky.contains(where: path.contains)
            }
            return ["copied": try await collect(chosen, store: store)]
        }
        store.registerNativeTool(name: "list_folder_media", description: "List the pictures, videos and sounds in a media folder on this Mac, in name order, without importing them. show_media_browser and set_media_browser_source show the same files in the Media bin.",
                                 inputs: CommandField.structure([CommandField("folder_id", "string", "Folder from list_media_folders."),
                                                                 CommandField("query", "string", "Part of the file name.", required: false)]),
                                 outputSchema: CommandField.structure([CommandField("files", "array", "Files with path, name, kind and the service media ID once used.", items: ["type": "object"])]), readOnly: true) { [weak store] args in
            guard let store, let folder = store.showSetup.mediaFolders.first(where: { $0.id == args["folder_id"] as? String }) else { throw StudioError("Choose a folder from list_media_folders.") }
            guard FileManager.default.fileExists(atPath: folder.path) else { throw StudioError("\(folder.name) cannot be found. Point it at its new place with update_media_folder.") }
            return ["files": files(in: folder, query: args["query"] as? String ?? "").prefix(500).map { url -> JSONRecord in
                var record: JSONRecord = ["path": url.path, "name": url.deletingPathExtension().lastPathComponent, "kind": kind(url)]
                record["media_id"] = existingMediaID(for: url, in: store)
                return record
            }]
        }
        store.registerNativeTool(name: "show_media_in_finder", description: "Show a linked video, or a file in a media folder, in the Mac's Finder or the iPad's Files app, as Show in Finder or Show in Files does in the Media bin.",
                                 inputs: CommandField.structure([CommandField("media_id", "string", "A linked video from list_media.", required: false),
                                                                 CommandField("path", "string", "Full path from list_folder_media.", required: false)]), outputSchema: PresentationCommands.ack) { [weak store] args in
            let asset = (args["media_id"] as? String).flatMap { id in store?.service.media.first { $0.id == id } }
            if args["media_id"] != nil, asset?.path == nil { throw StudioError("That media is kept inside the library, so it has no file of its own to show.") }
            guard let path = asset?.path ?? args["path"] as? String else { throw StudioError("Give a media_id or a path.") }
            guard FileManager.default.fileExists(atPath: path) else { throw StudioError("That file has moved or is missing.") }
            #if os(macOS)
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            #else
            FilesApp.show(URL(fileURLWithPath: path))
            #endif
            return ["ok": true]
        }
        store.registerNativeAsyncTool(name: "use_folder_media", description: "Use a picture, video or sound from a media folder. Pictures and videos join the service media once (using a file again reuses it) and can play on the Media layer at once; sounds join the music library and can play at once.",
                                      inputs: CommandField.structure([CommandField("path", "string", "Full path from list_folder_media."),
                                                                      CommandField("play", "boolean", "Play it now: pictures and videos on the Media layer of every following display, sounds in the music player.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("media_id", "string", "Service media, for pictures and videos.", required: false),
                                                                            CommandField("track_id", "string", "Music library track, for sounds.", required: false)])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let url = URL(fileURLWithPath: ((args["path"] as? String ?? "") as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError("That file is not on this Mac.") }
            let play = args["play"] as? Bool == true
            if kind(url) == "sound" {
                let existing = store.showSetup.audio.tracks.first { $0.path == url.path }?.id
                let id: String
                if let existing { id = existing } else {
                    let result = try await store.performAsync("add_music_files", ["paths": [url.path]])
                    id = (result["track_ids"] as? [String])?.first ?? ""
                }
                if play, !id.isEmpty { try store.perform("play_music_track", ["track_id": id]) }
                return ["track_id": id]
            }
            let id = try importFile(url, store: store)
            if play { try store.perform("play_service_media", ["media_id": id]) }
            return ["media_id": id]
        }
    }
}

/// Media folders on the Library page: add a folder, and open it in the Media bin.
struct MediaFoldersSection: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        DeskSection(title: "Media folders", detail: "Folders on this Mac shown in the Media bin; new files appear without importing") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(store.showSetup.mediaFolders) { folder in
                    let present = FileManager.default.fileExists(atPath: folder.path)
                    HStack {
                        Image(systemName: present ? "folder" : "exclamationmark.triangle").foregroundStyle(present ? Desk.accent : Desk.live)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.name).font(Desk.font(size: 12.5, weight: .semibold))
                            Text(present ? folder.path : "Cannot be found: " + folder.path).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("Subfolders", isOn: Binding(get: { folder.includesSubfolders }, set: { run("update_media_folder", ["folder_id": folder.id, "include_subfolders": $0]) }))
                            .font(Desk.font(size: 11.5))
                        Button("Show in Media bin") {
                            run("set_media_browser_source", ["folder_id": folder.id])
                            run("show_media_browser", ["visible": true])
                            run("open_workspace_view", ["view": "run"])
                        }.buttonStyle(DeskControl()).disabled(!present)
                        Button { run("remove_media_folder", ["folder_id": folder.id]) } label: { Image(systemName: "minus.circle") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Stop showing " + folder.name)
                    }
                }
                Button { run("open_file_chooser", ["purpose": "media_folder"]) } label: { Label("Add a folder…", systemImage: "plus") }.buttonStyle(DeskControl())
            }.deskCard()
        }
    }
}
