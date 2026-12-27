#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers

/// The Mac file panels that buttons such as Import files… and Move… open. Each one has a command that opens it, and
/// choosing a file runs the command that takes the path, so a chatbot that already knows the path can skip the panel.
/// Choosing a service, media for the library, lyrics or a slide's image has its own commands in ServiceFiles.
@MainActor
final class FileChooser: ObservableObject {
    static let shared = FileChooser()

    enum Purpose: String, CaseIterable {
        case logo
        case tickerFile = "ticker_file"
        case mediaFolder = "media_folder"
        case movedVideo = "moved_video"
        case music
        case importFiles = "import_files"
        case importToLibrary = "import_to_library"
        case proPresenterFolder = "propresenter_folder"
        case picturesAsSlides = "pictures_as_slides"
        case sermonNotes = "sermon_notes"
        case timeSong = "time_song_from_recording"
        case slidesFromRecording = "slides_from_recording"
        case moveLibrary = "move_library"
        case openLibrary = "open_library"
        case importKeyMappings = "import_key_mappings"
        case exportKeyMappings = "export_key_mappings"
        case streamPicture = "stream_picture"
        case usualStreamPicture = "usual_stream_picture"

        /// What choosing a file does, with the command that does the same from a path.
        var summary: String {
            switch self {
            case .logo: "the church logo (use_folder_media with play false, then set_logo)"
            case .tickerFile: "the text file the selected ticker box scrolls (edit_slide_object or edit_theme_element with ticker_source)"
            case .mediaFolder: "a folder for the Media bin (add_media_folder)"
            case .movedVideo: "where the linked video media_id is now (relink_media)"
            case .music: "songs for the playlist playlist_id, or the one shown (add_music_files)"
            case .importFiles: "songs and slides for this service (import_files)"
            case .importToLibrary: "songs and slides for the library (import_files with destination library)"
            case .proPresenterFolder: "ProPresenter's folder, to move everything in it (move_from_propresenter)"
            case .picturesAsSlides: "pictures or PDFs to make slides of (import_pictures_as_slides)"
            case .sermonNotes: "sermon notes to make slides of (import_document_as_slides)"
            case .timeSong: "a recording that times the selected song's slides (time_song_from_audio)"
            case .slidesFromRecording: "a recording to make slides from (make_slides_from_audio)"
            case .moveLibrary: "where to move the library folder (move_library)"
            case .openLibrary: "another library to open (open_library)"
            case .importKeyMappings: "a key mappings file to read (import_key_mappings)"
            case .exportKeyMappings: "where to save the key mappings (export_key_mappings)"
            case .streamPicture: "the picture for the stream in the sheet on the Live page (set_stream_details with picture_path)"
            case .usualStreamPicture: "the picture every stream starts with (set_usual_stream_details with picture_path)"
            }
        }
    }

    private enum Status: String, CaseIterable { case idle, choosing, working, completed, cancelled, failed }

    private var purpose: Purpose?
    private var status = Status.idle
    private var detail: String?
    #if os(macOS)
    private var panel: NSSavePanel?
    #else
    private var panel: UIDocumentPickerViewController?
    private var answer: PickerAnswer?
    #endif
    private weak var store: StudioStore?

    private init() {}

    func register(in store: StudioStore) {
        self.store = store
        let purposes = Purpose.allCases.map(\.rawValue)
        let state = CommandField.structure([
            CommandField("status", "string", "Whether a panel is open, its choice is being used, or how the last one ended.", choices: Status.allCases.map(\.rawValue)),
            CommandField("purpose", "string", "What the panel is for.", required: false, choices: purposes),
            CommandField("detail", "string", "Why the choice could not be used.", required: false)
        ])
        store.registerNativeTool(name: "open_file_chooser", description: "Open the Mac's file panel so the operator can choose a file, as the matching button does. It returns at once; read get_file_chooser for how it ended. With a path in hand, use the command named for each purpose instead. The purposes are "
                                 + Purpose.allCases.map { "\($0.rawValue): \($0.summary)" }.joined(separator: "; ") + ".",
                                 inputs: CommandField.structure([
                                    CommandField("purpose", "string", "What to choose.", choices: purposes),
                                    CommandField("media_id", "string", "The linked video, for moved_video.", required: false),
                                    CommandField("playlist_id", "string", "The playlist, for music. Defaults to the one the Music tab shows.", required: false)
                                 ]), outputSchema: state) { [self] args in
            guard let purpose = Purpose(rawValue: args["purpose"] as? String ?? "") else { throw StudioError("Choose what the file is for.") }
            try open(purpose, args)
            return record
        }
        store.registerNativeTool(name: "get_file_chooser", description: "Read whether a file panel opened by open_file_chooser is still open, and how the last one ended.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeTool(name: "close_file_chooser", description: "Close the file panel opened by open_file_chooser without choosing, as Cancel does.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            guard let panel else { throw StudioError("No file panel is open.") }
            #if os(macOS)
            panel.cancel(nil)
            #else
            panel.dismiss(animated: true)
            #endif
            finish(.cancelled)
            return record
        }
    }

    private var record: JSONRecord {
        var result: JSONRecord = ["status": status.rawValue]
        result["purpose"] = purpose?.rawValue
        result["detail"] = detail
        return result
    }

    private func finish(_ next: Status, _ words: String? = nil) {
        panel = nil
        #if os(iOS)
        answer = nil
        #endif
        status = next
        detail = words
    }

    // MARK: The panel

    private func open(_ purpose: Purpose, _ args: JSONRecord) throws {
        guard let store else { throw StudioError("Open Screens first.") }
        guard panel == nil else { throw StudioError("Finish with the file panel that is open first.") }
        guard status != .working else { throw StudioError("Screens is still using the last file chosen.") }
        let use = try action(for: purpose, args, in: store)
        #if os(iOS)
        try present(purpose, args, in: store, use: use)
        #else
        let next: NSSavePanel
        if purpose == .exportKeyMappings {
            next = NSSavePanel()
            next.allowedContentTypes = [.json]
            next.nameFieldStringValue = "Screens Key Mappings.json"
        } else {
            let chooser = NSOpenPanel()
            configure(chooser, for: purpose, args, in: store)
            next = chooser
        }
        self.purpose = purpose
        panel = next
        status = .choosing
        detail = nil
        let answered: (NSApplication.ModalResponse) -> Void = { [weak self, weak next] response in
            guard let self, let next, self.panel === next else { return }
            let paths = (next as? NSOpenPanel)?.urls.map(\.path) ?? next.url.map { [$0.path] } ?? []
            guard response == .OK, !paths.isEmpty else { return self.finish(.cancelled) }
            self.finish(.working)
            Task { @MainActor in
                do {
                    try await use(paths)
                    self.finish(.completed)
                } catch {
                    self.finish(.failed, error.localizedDescription)
                    // Pages with a line under their heading have already said so there.
                    if !Self.reportsOnPage(purpose) { ServiceFiles.shared.issue = error.localizedDescription }
                }
            }
        }
        if let window = NSApp.keyWindow ?? OperatorInterface.activeWindow, window.isVisible, window.attachedSheet == nil, window.sheetParent == nil {
            next.beginSheetModal(for: window, completionHandler: answered)
        } else {
            next.begin(completionHandler: answered)
        }
        #endif
    }

    /// Uses the chosen files, as each panel's OK does.
    private func use(_ paths: [String], for purpose: Purpose, with use: @escaping ([String]) async throws -> Void) {
        finish(.working)
        Task { @MainActor in
            do {
                try await use(paths)
                self.finish(.completed)
            } catch {
                self.finish(.failed, error.localizedDescription)
                // Pages with a line under their heading have already said so there.
                if !Self.reportsOnPage(purpose) { ServiceFiles.shared.issue = error.localizedDescription }
            }
        }
    }

    #if os(iOS)
    /// The iPad's document picker in place of the Mac's file panel, with the same choices for each purpose. Folders
    /// stay open to Screens while it runs; a file is copied in for Screens to read.
    private func present(_ purpose: Purpose, _ args: JSONRecord, in store: StudioStore, use: @escaping ([String]) async throws -> Void) throws {
        guard let host = OperatorInterface.activeWindow?.rootViewController.map(Self.topmost) else { throw StudioError("Open the Screens window first.") }
        let folders: [Purpose] = [.mediaFolder, .proPresenterFolder, .moveLibrary, .exportKeyMappings]
        let types = folders.contains(purpose) ? [UTType.folder] : Self.types(for: purpose)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: !folders.contains(purpose))
        picker.allowsMultipleSelection = [.music, .importFiles, .importToLibrary, .picturesAsSlides].contains(purpose)
        let answer = PickerAnswer { [weak self] urls in
            guard let self, self.panel === picker else { return }
            guard !urls.isEmpty else { return self.finish(.cancelled) }
            // A folder chosen in Files is Screens' to use only while it says so.
            if folders.contains(purpose) { urls.forEach { _ = $0.startAccessingSecurityScopedResource() } }
            var paths = urls.map(\.path)
            if purpose == .exportKeyMappings { paths = [urls[0].appendingPathComponent("Screens Key Mappings.json").path] }
            self.use(paths, for: purpose, with: use)
        }
        picker.delegate = answer
        self.answer = answer
        self.purpose = purpose
        panel = picker
        status = .choosing
        detail = nil
        host.present(picker, animated: true)
    }

    private static func topmost(_ controller: UIViewController) -> UIViewController {
        controller.presentedViewController.map(topmost) ?? controller
    }

    /// What each purpose may choose, as the Mac's panel allows.
    private static func types(for purpose: Purpose) -> [UTType] {
        switch purpose {
        case .logo: DeskMediaFiles.allowed
        case .tickerFile: [.plainText, .text]
        case .movedVideo: [.mpeg4Movie, .quickTimeMovie]
        case .music: [.audio, .folder]
        case .timeSong, .slidesFromRecording: [.audio, .movie]
        case .importKeyMappings: [.json]
        case .streamPicture, .usualStreamPicture: [.image]
        case .importFiles, .importToLibrary, .picturesAsSlides, .sermonNotes, .openLibrary: [.item, .folder]
        case .mediaFolder, .proPresenterFolder, .moveLibrary, .exportKeyMappings: [.folder]
        }
    }
    #endif

    private static func reportsOnPage(_ purpose: Purpose) -> Bool {
        [.importFiles, .importToLibrary, .picturesAsSlides, .sermonNotes, .timeSong, .slidesFromRecording].contains(purpose)
    }

    #if os(macOS)
    private func configure(_ panel: NSOpenPanel, for purpose: Purpose, _ args: JSONRecord, in store: StudioStore) {
        switch purpose {
        case .logo:
            panel.allowedContentTypes = DeskMediaFiles.allowed
            panel.message = "Choose the church logo"
        case .tickerFile:
            panel.allowedContentTypes = [.plainText, .text]
            panel.message = "Choose a text file. Each line becomes one ticker item, and edits to the file show up on its own."
        case .mediaFolder:
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.prompt = "Show in Media bin"
        case .proPresenterFolder:
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.prompt = "Move"
            panel.message = "Choose ProPresenter's folder, usually ProPresenter in Documents"
        case .movedVideo:
            panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
            let name = store.service.media.first { $0.id == args["media_id"] as? String }?.name ?? "the video"
            panel.message = "Where is \(name) now?"
        case .music:
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = true
            panel.allowedContentTypes = [.audio]
        case .importFiles, .importToLibrary, .picturesAsSlides:
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = true
        case .timeSong, .slidesFromRecording: panel.allowedContentTypes = [.audio, .movie]
        case .moveLibrary:
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
        case .importKeyMappings: panel.allowedContentTypes = [.json]
        case .streamPicture, .usualStreamPicture:
            panel.allowedContentTypes = [.image]
            panel.message = "Choose a wide picture, 1280 × 720 or larger."
        case .sermonNotes, .openLibrary, .exportKeyMappings: break
        }
    }
    #endif

    // MARK: What the choice does

    /// The command each choice runs. Anything it needs is checked before the panel opens, and what it acts on is fixed
    /// then too, so choosing another slide while the panel is open doesn't change the outcome.
    private func action(for purpose: Purpose, _ args: JSONRecord, in store: StudioStore) throws -> ([String]) async throws -> Void {
        func one(_ name: String, _ key: String, _ more: JSONRecord = [:]) -> ([String]) async throws -> Void {
            { paths in _ = try await store.performAsync(name, more.merging([key: paths[0]]) { _, path in path }) }
        }
        func library(_ name: String, _ fields: @escaping ([String]) -> JSONRecord) -> ([String]) async throws -> Void {
            { try await LibraryDesk.work(name, fields($0), in: store) }
        }
        func band(_ name: String, _ fields: @escaping ([String]) -> JSONRecord) -> ([String]) async throws -> Void {
            { try await DirectorDesk.work(name, fields($0), in: store) }
        }
        switch purpose {
        case .logo:
            return { paths in
                let placed = try store.perform("place_media", ["target": "library", "assets": [try DeskMediaFiles.record(file: URL(fileURLWithPath: paths[0]))]])
                guard let id = (placed["media_ids"] as? [String])?.first else { throw StudioError("That file could not be added.") }
                try store.perform("set_logo", ["media_id": id])
            }
        case .tickerFile:
            // The theme and stage editors share one selection; anywhere else it is the slide editor's.
            if DeskNavigation.shared.destination == .themes {
                guard let theme = store.selectedPresentationTheme, let box = store.selectedThemeElement else { throw StudioError("Select a ticker box first.") }
                return one("edit_theme_element", "ticker_source", ["theme_id": theme.id, "element_id": box.id])
            }
            guard let box = EditorWorkspaceState.shared.selection(in: store).objectID else { throw StudioError("Select a ticker box first.") }
            return one("edit_slide_object", "ticker_source", ["object_id": box])
        case .mediaFolder:
            return { paths in
                let added = try store.perform("add_media_folder", ["path": paths[0]])
                if let id = added["folder_id"] { try store.perform("set_media_browser_source", ["folder_id": id]) }
            }
        case .movedVideo:
            guard let id = args["media_id"] as? String, store.service.media.contains(where: { $0.id == id && $0.isLinked }) else { throw StudioError("Choose a linked video from list_media.") }
            return one("relink_media", "path", ["media_id": id])
        case .music:
            guard let id = args["playlist_id"] as? String ?? ScreenChoices.shared.shownPlaylistID(in: store) else { throw StudioError("Make a playlist first.") }
            guard store.showSetup.musicPlaylists.contains(where: { $0.id == id }) else { throw StudioError("Choose a playlist from list_music.") }
            return { paths in _ = try await store.performAsync("add_music_files", ["paths": paths, "playlist_id": id]) }
        case .importFiles: return library("import_files") { ["paths": $0] }
        case .importToLibrary: return library("import_files") { ["paths": $0, "destination": "library"] }
        case .proPresenterFolder: return one("move_from_propresenter", "path")
        case .picturesAsSlides: return library("import_pictures_as_slides") { ["paths": $0] }
        case .sermonNotes: return library("import_document_as_slides") { ["source": $0[0]] }
        case .timeSong:
            guard let item = store.selectedItem else { throw StudioError("Select a song first.") }
            return band("time_song_from_audio") { ["item_id": item.id, "audio_path": $0[0]] }
        case .slidesFromRecording:
            return band("make_slides_from_audio") { ["audio_path": $0[0], "title": URL(fileURLWithPath: $0[0]).deletingPathExtension().lastPathComponent] }
        case .moveLibrary: return one("move_library", "folder")
        case .openLibrary: return one("open_library", "path")
        case .importKeyMappings: return one("import_key_mappings", "path")
        case .exportKeyMappings: return one("export_key_mappings", "path")
        case .streamPicture: return one("set_stream_details", "picture_path")
        case .usualStreamPicture: return one("set_usual_stream_details", "picture_path")
        }
    }
}

#if os(iOS)
/// Hears how the document picker ended.
private final class PickerAnswer: NSObject, UIDocumentPickerDelegate {
    let answered: @MainActor ([URL]) -> Void
    init(_ answered: @escaping @MainActor ([URL]) -> Void) { self.answered = answered }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        MainActor.assumeIsolated { answered(urls) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        MainActor.assumeIsolated { answered([]) }
    }
}
#endif
