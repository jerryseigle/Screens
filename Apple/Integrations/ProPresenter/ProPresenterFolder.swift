import AVFoundation
import Foundation

/// ProPresenter's folder on this computer: what is in it, and all of it read into Screens' own services, presentations,
/// media, music, layouts and show setup. ProPresenter doesn't need to be open, and its files are only read.
struct ProPresenterFolder {
    /// What a move can bring over.
    enum Part: String, CaseIterable {
        case library, playlists, media, music, themes, overlays
        case stageLayouts = "stage_layouts"
        case timers, messages
        case sectionsAndLabels = "sections_and_labels"

        /// Words for a count, such as "12 presentations".
        func words(_ count: Int) -> String {
            let names: (String, String) = switch self {
            case .library: ("presentation", "presentations")
            case .playlists: ("service", "services")
            case .media: ("image or video", "images and videos")
            case .music: ("music track", "music tracks")
            case .themes: ("theme layout", "theme layouts")
            case .overlays: ("overlay", "overlays")
            case .stageLayouts: ("stage layout", "stage layouts")
            case .timers: ("timer", "timers")
            case .messages: ("message", "messages")
            case .sectionsAndLabels: ("section or label", "sections and labels")
            }
            return "\(count.formatted()) \(count == 1 ? names.0 : names.1)"
        }
    }

    struct Request {
        var parts = Set(Part.allCases)
        /// Only these libraries or playlists, by name. Nil brings all of them.
        var libraries: Set<String>?
        var playlists: Set<String>?
        /// Bring things already moved again, over the copies in Screens.
        var replaces = false
    }

    /// What Screens already has, so a second move adds only what is new.
    struct Known {
        var ids: Set<String> = []
        var sectionNames: [String] = [], labelNames: [String] = []

        init() {}
        init(_ session: StudioSession) {
            let show = session.showSetup
            ids = Set((session.savedPresentations ?? []).map(\.id) + session.scheduledServices.map(\.id) + show.mediaFolders.map(\.id)
                      + show.audio.tracks.map(\.id) + show.musicPlaylists.map(\.id) + session.availablePresentationThemes.map(\.id)
                      + show.overlays.map(\.id) + show.timers.map(\.id) + show.messages.map(\.id))
            sectionNames = show.sectionsAndLabels.sections.map(\.name)
            labelNames = show.sectionsAndLabels.labels.map(\.name)
        }
    }

    /// Why something couldn't come over, in a sentence with what to do, and what it was.
    struct Problem: Equatable, Identifiable {
        var reason: String
        var names: [String]
        var id: String { reason }
        var record: JSONRecord { ["reason": reason, "names": names] }
    }

    /// Everything read, ready to be added to the library in one edit.
    struct Haul {
        var presentations: [LibraryPresentation] = []
        var services: [ServicePlan] = []
        var serviceFolders: [(name: String, ids: [String])] = []
        var mediaFolders: [MediaFolder] = []
        var tracks: [MusicTrack] = []
        var musicPlaylists: [MusicPlaylist] = []
        var galleries: [PresentationThemeGallery] = []
        var layouts: [PresentationTheme] = []
        var overlays: [OverlayDesign] = []
        var timers: [ShowTimer] = []
        var messages: [MessageTemplate] = []
        var sections: [SavedSection] = []
        var labels: [SavedLabel] = []
        var counts: [Part: Int] = [:]
        /// Things left alone because an earlier move brought them.
        var alreadyHere = 0
        var problems: [Problem] = []

        mutating func problem(_ reason: String, _ names: [String]) {
            guard !names.isEmpty else { return }
            if let index = problems.firstIndex(where: { $0.reason == reason }) { problems[index].names += names }
            else { problems.append(Problem(reason: reason, names: names)) }
        }
    }

    struct Contents: Equatable {
        struct Library: Equatable { var name: String; var presentations: Int }
        var folder: String
        var libraries: [Library] = []
        var playlists: [String] = [], mediaPlaylists: [String] = [], musicPlaylists: [String] = [], themes: [String] = []
        var mediaFiles = 0, mediaBytes = 0
        var timers = 0, messages = 0, overlays = 0, stageLayouts = 0
        var presentations: Int { libraries.reduce(0) { $0 + $1.presentations } }

        var record: JSONRecord {
            ["found": true, "folder": folder, "presentations": presentations, "libraries": libraries.map { ["name": $0.name, "presentations": $0.presentations] },
             "playlists": playlists, "media_playlists": mediaPlaylists, "music_playlists": musicPlaylists, "media_files": mediaFiles, "media_bytes": mediaBytes,
             "themes": themes, "timers": timers, "messages": messages, "overlays": overlays, "stage_layouts": stageLayouts]
        }

        /// What the page says it found, such as "210 presentations, 34 playlists and 512 media files".
        var words: String {
            var parts: [String] = []
            func add(_ count: Int, _ one: String, _ many: String) { if count > 0 { parts.append("\(count.formatted()) \(count == 1 ? one : many)") } }
            add(presentations, "presentation", "presentations")
            add(playlists.count, "playlist", "playlists")
            add(mediaFiles, "media file", "media files")
            add(themes.count, "theme", "themes")
            return parts.isEmpty ? "nothing to move" : parts.formatted(.list(type: .and))
        }
    }

    let url: URL

    // MARK: Finding it

    /// The folder ProPresenter is set to use on this Mac, or its usual place.
    static func usual() -> ProPresenterFolder? {
        #if os(macOS)
        var places: [URL] = []
        if let chosen = CFPreferencesCopyAppValue("applicationShowDirectory" as CFString, "com.renewedvision.propresenter" as CFString) as? String {
            places.append(chosen.hasPrefix("file:") ? URL(string: chosen) ?? URL(fileURLWithPath: chosen) : URL(fileURLWithPath: (chosen as NSString).expandingTildeInPath))
        }
        places.append(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ProPresenter"))
        return places.lazy.compactMap { try? ProPresenterFolder(at: $0) }.first
        #else
        // iPadOS keeps other apps' folders away until the operator picks one.
        return nil
        #endif
    }

    /// Takes the ProPresenter folder, or a folder just inside or around it.
    init(at url: URL) throws {
        func holdsLibrary(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.appendingPathComponent("Libraries").path) }
        let places = [url, url.appendingPathComponent("ProPresenter"), url.deletingLastPathComponent(), url.deletingLastPathComponent().deletingLastPathComponent()]
        guard let found = places.first(where: holdsLibrary) else {
            throw StudioError("\(url.lastPathComponent) isn't a ProPresenter folder. Choose the folder that has Libraries and Playlists in it, usually ProPresenter in Documents.")
        }
        self.url = found.standardizedFileURL
    }

    private func data(_ path: String) -> Data? { try? Data(contentsOf: url.appendingPathComponent(path), options: .mappedIfSafe) }

    private func folders(in path: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url.appendingPathComponent(path), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }.sorted(by: Self.byName)
    }

    private static func byName(_ a: URL, _ b: URL) -> Bool { a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending }

    private func files(in folder: URL, _ wanted: (String) -> Bool) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: .skipsHiddenFiles)
        return (walker?.compactMap { $0 as? URL } ?? []).filter { wanted($0.pathExtension.lowercased()) }.sorted(by: Self.byName)
    }

    private func presentationFiles(in library: URL) -> [URL] { files(in: library) { $0 == "pro" } }
    private var mediaFiles: [URL] { files(in: url.appendingPathComponent("Media"), ProPresenterMedia.playable.contains) }
    private func playlists(_ kind: String) -> [ProPresenterFiles.Playlist] { data("Playlists/" + kind).map(ProPresenterFiles.playlists) ?? [] }

    /// Counts what is there without bringing anything over.
    func contents() throws -> Contents {
        // Reading the folder fails here, with macOS's reason, when Screens isn't allowed to see it.
        do { _ = try FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("Libraries").path) }
        catch { throw StudioError("Screens can't read the ProPresenter folder. Allow Files and Folders in Settings › General › Permissions, then try again.") }
        var result = Contents(folder: url.path)
        result.libraries = folders(in: "Libraries").map { .init(name: $0.lastPathComponent, presentations: presentationFiles(in: $0).count) }
        result.playlists = playlists("Library").filter { !$0.entries.isEmpty }.map(\.name)
        result.mediaPlaylists = playlists("Media").filter { !$0.entries.isEmpty }.map(\.name)
        result.musicPlaylists = playlists("Audio").filter { !$0.entries.isEmpty }.map(\.name)
        let media = mediaFiles
        result.mediaFiles = media.count
        result.mediaBytes = media.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        result.themes = folders(in: "Themes").filter { data("Themes/\($0.lastPathComponent)/Theme") != nil }.map(\.lastPathComponent)
        result.timers = data("Configuration/Timers").map { ProPresenterFiles.timers($0).count } ?? 0
        result.messages = data("Configuration/Messages").map { ProPresenterFiles.messages($0).count } ?? 0
        result.overlays = data("Configuration/Props").map { ProPresenterFiles.overlays($0) { _ in nil }.count } ?? 0
        result.stageLayouts = data("Configuration/Stage").map { ProPresenterFiles.stageLayouts($0) { _ in nil }.count } ?? 0
        return result
    }

    // MARK: Reading it

    /// Reads everything asked for and copies its media. Runs off the main thread; `progress` hears how far along it is
    /// and what it is reading. Throws CancellationError when the task is cancelled.
    func read(_ request: Request, known: Known, media: ProPresenterMedia, mediaFolder: URL, musicFolder: URL, progress: (Double, String) -> Void) throws -> Haul {
        var haul = Haul()
        // Kept apart from the haul, which is being added to while this is asked.
        var alreadyHere = Set<String>()
        func isNew(_ id: String) -> Bool {
            if request.replaces || !known.ids.contains(id) { return true }
            alreadyHere.insert(id)
            return false
        }
        let assets = mediaFiles
        try checkSpace(for: request.parts.contains(.media) ? assets : [], at: mediaFolder)

        // Media first, so slides point at the copies in their playlists' folders.
        if request.parts.contains(.media) {
            let playlists = self.playlists("Media").filter { !$0.entries.isEmpty }
            var names = Set<String>(), done = 0
            let total = Double(max(1, playlists.reduce(0) { $0 + $1.entries.count } + assets.count))
            func copy(_ source: URL, to folder: URL) throws {
                try Task.checkCancellation()
                done += 1
                progress(Double(done) / total * 0.5, "Copying \(source.lastPathComponent)")
                guard ProPresenterMedia.playable.contains(source.pathExtension.lowercased()) else { return media.note(unusable: source.lastPathComponent) }
                let before = media.made.count
                _ = try media.place(source, in: folder)
                if media.made.count > before { haul.counts[.media, default: 0] += 1 }
            }
            for playlist in playlists {
                let folder = mediaFolder.appendingPathComponent(Self.folderName(playlist, taken: &names))
                for case .media(_, let file) in playlist.entries {
                    if let source = media.source(file) { try copy(source, to: folder) } else { media.note(missing: (file.path as NSString).lastPathComponent) }
                }
                guard FileManager.default.fileExists(atPath: folder.path) else { continue }
                let id = ProPresenterFiles.screensID("media", playlist.id)
                if !known.ids.contains(id) { haul.mediaFolders.append(MediaFolder(id: id, name: folder.lastPathComponent, path: folder.path)) }
            }
            let music = Set(self.playlists("Audio").flatMap(\.entries).compactMap { entry -> String? in
                if case .media(_, let file) = entry { return media.source(file).map(ProPresenterMedia.key) }
                return nil
            })
            let other = mediaFolder.appendingPathComponent(ProPresenterMedia.otherFolder)
            for source in assets where !media.isPlaced(source) && !music.contains(ProPresenterMedia.key(source)) { try copy(source, to: other) }
        }

        if request.parts.contains(.music) { try readMusic(isNew: isNew, media: media, to: musicFolder, into: &haul, progress: progress) }
        try readPresentations(request, isNew: isNew, media: media, musicFolder: musicFolder, into: &haul, progress: progress)

        haul.counts[.music] = haul.tracks.count
        progress(0.95, "Reading themes and settings")
        if request.parts.contains(.themes) {
            for folder in folders(in: "Themes") {
                try Task.checkCancellation()
                guard let data = data("Themes/\(folder.lastPathComponent)/Theme") else { continue }
                let gallery = PresentationThemeGallery(id: ProPresenterFiles.screensID("gallery", folder.lastPathComponent), name: folder.lastPathComponent)
                let layouts = ProPresenterFiles.themeLayouts(data, galleryID: gallery.id, media: media.asset).filter { isNew($0.id) }
                guard !layouts.isEmpty else { continue }
                haul.galleries.append(gallery)
                add(layouts, as: .themes, to: &haul)
            }
        }
        if request.parts.contains(.overlays), let data = data("Configuration/Props") {
            let overlays = ProPresenterFiles.overlays(data, media: media.asset).filter { isNew($0.overlay.id) }
            let layouts = add(overlays.map(\.layout), as: nil, to: &haul)
            haul.overlays = overlays.map(\.overlay).filter { layouts.contains($0.layoutID) }
            haul.counts[.overlays] = haul.overlays.count
        }
        if request.parts.contains(.stageLayouts), let data = data("Configuration/Stage") {
            add(ProPresenterFiles.stageLayouts(data, media: media.asset).filter { isNew($0.id) }, as: .stageLayouts, to: &haul)
        }
        if request.parts.contains(.timers), let data = data("Configuration/Timers") {
            haul.timers = ProPresenterFiles.timers(data).filter { isNew($0.id) && (try? $0.validate()) != nil }
            haul.counts[.timers] = haul.timers.count
        }
        if request.parts.contains(.messages), let data = data("Configuration/Messages") {
            haul.messages = ProPresenterFiles.messages(data).filter { isNew($0.id) && (try? $0.validate()) != nil }
            haul.counts[.messages] = haul.messages.count
        }
        if request.parts.contains(.sectionsAndLabels) {
            // Screens' own Verse, Chorus and other names keep the colors and keys the church chose here.
            haul.sections = Self.new(data("Configuration/Groups").map(ProPresenterFiles.savedSections) ?? [], than: known.sectionNames, name: \.name)
            haul.labels = Self.new(data("Configuration/Labels").map(ProPresenterFiles.savedLabels) ?? [], than: known.labelNames, name: \.name)
            haul.counts[.sectionsAndLabels] = haul.sections.count + haul.labels.count
        }
        // Slides can copy a video that no media playlist has.
        let other = mediaFolder.appendingPathComponent(ProPresenterMedia.otherFolder), otherID = ProPresenterFiles.screensID("media", "other")
        if FileManager.default.fileExists(atPath: other.path), !known.ids.contains(otherID) {
            haul.mediaFolders.append(MediaFolder(id: otherID, name: ProPresenterMedia.otherFolder, path: other.path))
        }
        haul.problem("These files are missing on this computer. Find them, then add them to the slides or the Media bin.", media.missing)
        haul.problem("Screens can't play these files. Convert videos to MP4 or MOV, then add them again.", media.unusable)
        noteFonts(in: &haul)
        haul.alreadyHere = alreadyHere.count
        try Task.checkCancellation()
        return haul
    }

    private static func new<T>(_ items: [T], than existing: [String], name: KeyPath<T, String>) -> [T] {
        var names = existing
        return items.filter { item in
            guard !names.contains(where: { $0.matchesName(item[keyPath: name]) }) else { return false }
            names.append(item[keyPath: name])
            return true
        }
    }

    /// Keeps the layouts that are sound, and returns their IDs.
    @discardableResult
    private func add(_ layouts: [PresentationTheme], as part: Part?, to haul: inout Haul) -> Set<String> {
        var added = Set<String>()
        for layout in layouts where !haul.layouts.contains(where: { $0.id == layout.id }) {
            do {
                try layout.validate()
                haul.layouts.append(layout)
                added.insert(layout.id)
            } catch { haul.problem("These layouts couldn't be read. Make them again in Screens.", [layout.name]) }
        }
        if let part { haul.counts[part, default: 0] += added.count }
        return added
    }

    private static func folderName(_ playlist: ProPresenterFiles.Playlist, taken: inout Set<String>) -> String {
        let clean = playlist.name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let base = clean.isEmpty ? "Playlist" : clean
        var name = base, number = 2
        while !taken.insert(name.lowercased()).inserted { name = "\(base) \(number)"; number += 1 }
        return name
    }

    /// Copies on the same Mac drive take no space. On another drive there has to be room.
    private func checkSpace(for files: [URL], at destination: URL) throws {
        guard !files.isEmpty else { return }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let here = try? destination.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsFileCloningKey, .volumeAvailableCapacityForImportantUsageKey])
        let there = try? url.resourceValues(forKeys: [.volumeIdentifierKey])
        if here?.volumeSupportsFileCloning == true, let a = here?.volumeIdentifier, let b = there?.volumeIdentifier, a.isEqual(b) { return }
        let needed = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        if let free = here?.volumeAvailableCapacityForImportantUsage, free < needed + 1_000_000_000 {
            throw StudioError("There isn't room for ProPresenter's media. It needs \(needed.formatted(.byteCount(style: .file))) and \(free.formatted(.byteCount(style: .file))) is free. Make room, then try again.")
        }
    }

    // MARK: Music

    private func readMusic(isNew: (String) -> Bool, media: ProPresenterMedia, to folder: URL, into haul: inout Haul, progress: (Double, String) -> Void) throws {
        for playlist in playlists("Audio") where !playlist.entries.isEmpty {
            var ids: [String] = []
            for case .media(let name, let file) in playlist.entries {
                try Task.checkCancellation()
                progress(0.5, "Copying \((file.path as NSString).lastPathComponent)")
                if let id = try addTrack(file, name: name, isNew: isNew, media: media, to: folder, into: &haul) { ids.append(id) }
            }
            let id = ProPresenterFiles.screensID("music", playlist.id)
            if !ids.isEmpty, isNew(id) { haul.musicPlaylists.append(MusicPlaylist(id: id, name: playlist.name, trackIDs: ids)) }
        }
    }

    /// Copies an audio file into the music library once, and returns its track. Nil when the file can't be used.
    private func addTrack(_ file: ProPresenterFiles.MediaFile, name: String, isNew: (String) -> Bool, media: ProPresenterMedia, to folder: URL, into haul: inout Haul) throws -> String? {
        let id = ProPresenterFiles.trackID(file)
        if haul.tracks.contains(where: { $0.id == id }) { return id }
        guard let source = media.source(file) else { media.note(missing: (file.path as NSString).lastPathComponent); return nil }
        guard MediaFolders.sounds.contains(source.pathExtension.lowercased()) else { media.note(unusable: source.lastPathComponent); return nil }
        guard isNew(id) else { return id }
        let place = try media.place(source, in: folder)
        let sound = file.duration > 0 ? nil : try? AVAudioFile(forReading: place)
        let seconds = sound.map { Double($0.length) / $0.processingFormat.sampleRate } ?? file.duration
        haul.tracks.append(MusicTrack(id: id, name: name, path: place.path, duration: seconds.isFinite ? seconds : 0, fileType: place.pathExtension.lowercased()))
        return id
    }

    // MARK: Presentations and playlists

    private func readPresentations(_ request: Request, isNew: (String) -> Bool, media: ProPresenterMedia, musicFolder: URL, into haul: inout Haul, progress: (Double, String) -> Void) throws {
        let wantsLibrary = request.parts.contains(.library), wantsPlaylists = request.parts.contains(.playlists)
        guard wantsLibrary || wantsPlaylists else { return }
        var read: [String: LibraryPresentation?] = [:], ids = Set<String>(), unreadable: [String] = [], lostActions: [String] = []
        /// Reads a presentation once, however many playlists use it.
        func presentation(_ file: URL) -> LibraryPresentation? {
            let key = ProPresenterMedia.key(file)
            if let known = read[key] { return known }
            let title = file.deletingPathExtension().lastPathComponent
            var result: LibraryPresentation?
            do {
                let found = try ProPresenterFiles.presentation(Data(contentsOf: file, options: .mappedIfSafe), title: title, media: media.asset)
                var id = ProPresenterFiles.screensID("presentation", found.id)
                // A presentation copied in Finder keeps the ID of the one it came from.
                if !ids.insert(id).inserted { id += "-" + MediaAsset.linkedIdentifier(for: key).suffix(12); ids.insert(id) }
                var item = found.item, lost = found.lostActions
                for sound in found.sounds where try addTrack(sound, name: sound.name, isNew: isNew, media: media, to: musicFolder, into: &haul) == nil {
                    item.removeTrack(ProPresenterFiles.trackID(sound))
                    lost += 1
                }
                item.section = item.kind == .song ? "Worship" : "Service"
                try ServicePlan(title: title, items: [item], media: found.media).validate(previousMedia: found.media)
                result = LibraryPresentation(id: id, sourceServiceID: "import", item: item, media: found.media)
                if lost > 0 { lostActions.append(title) }
            } catch { unreadable.append(title) }
            read[key] = result
            return result
        }

        let libraries = folders(in: "Libraries").filter { request.libraries?.contains($0.lastPathComponent) ?? true }
        let files = libraries.flatMap(presentationFiles)
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            progress(0.5 + 0.4 * Double(index) / Double(files.count), "Reading \(file.deletingPathExtension().lastPathComponent)")
            // Read even when only playlists are wanted, so copies get the same IDs in every move.
            guard let entry = autoreleasepool(invoking: { presentation(file) }), wantsLibrary, isNew(entry.id) else { continue }
            haul.presentations.append(entry)
        }
        haul.counts[.library] = haul.presentations.count

        if wantsPlaylists {
            var missing: [String] = [], unknown: [String] = [], folders: [(name: String, ids: [String])] = []
            for playlist in playlists("Library") where !playlist.entries.isEmpty && request.playlists?.contains(playlist.name) ?? true {
                try Task.checkCancellation()
                progress(0.9, "Reading \(playlist.name)")
                let id = ProPresenterFiles.screensID("playlist", playlist.id)
                guard isNew(id) else { continue }
                var plan = ServicePlan(id: id, title: playlist.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Service" : playlist.name, items: [])
                var section = "Service", mediaIDs = Set<String>()
                func placeholder(_ name: String) {
                    var item = ServiceItem(title: name, section: section, kind: .message, slides: [])
                    item.placeholder = true
                    plan.items.append(item)
                }
                for entry in playlist.entries {
                    switch entry {
                    case .header(let name): section = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Service" : name
                    case .presentation(let name, let path, let relative, let arrangement):
                        let file = [relative.map { url.appendingPathComponent($0) }, URL(fileURLWithPath: path)].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
                        guard let file, let source = presentation(file) else {
                            if file == nil { missing.append(name) }
                            placeholder(name)
                            continue
                        }
                        // The same song can be in a service twice, so each place gets a copy of its own.
                        var item = source.item.independentCopy()
                        item.section = section
                        let chosen = arrangement.map { ProPresenterFiles.screensID("arrangement", $0) }
                        item.arrangementID = item.arrangements?.first { $0.id == chosen }?.id
                        plan.items.append(item)
                        plan.media += source.media.filter { mediaIDs.insert($0.id).inserted }
                    case .media(let name, let file):
                        guard file.kind != .audio, let asset = media.asset(for: file) else { placeholder(name); continue }
                        let slide = StudioSlide(label: SectionsAndLabels.plainLabel, theme: .ink, objects: [], backgroundMediaID: asset.id, triggersTheme: false)
                        plan.items.append(ServiceItem(title: name, section: section, kind: .message, slides: [slide]))
                        if mediaIDs.insert(asset.id).inserted { plan.media.append(asset) }
                    case .other(let name):
                        unknown.append(name)
                        placeholder(name)
                    }
                }
                do { try plan.validate(previousMedia: plan.media) } catch { unreadable.append(playlist.name); continue }
                haul.services.append(plan)
                if let folder = playlist.folder {
                    if let index = folders.firstIndex(where: { $0.name == folder }) { folders[index].ids.append(id) } else { folders.append((folder, [id])) }
                }
            }
            haul.serviceFolders = folders
            haul.counts[.playlists] = haul.services.count
            haul.problem("These were in a playlist but their files are gone. Their places are kept in the service.", missing)
            haul.problem("These playlist items are a kind Screens doesn't know. Their places are kept in the service.", unknown)
        }
        haul.problem("These couldn't be read. Open them in ProPresenter and save them again, then move again.", unreadable)
        haul.problem("Some slides here also ran something Screens couldn't bring, such as a macro or a message. Add it again with the slide's Add action menu.", lostActions)
    }

    private func noteFonts(in haul: inout Haul) {
        let slides = (haul.presentations.map(\.item) + haul.services.flatMap(\.items)).flatMap(\.slides).flatMap(\.objects) + haul.layouts.flatMap(\.elements)
        let fonts = Set(slides.filter { $0.elementKind == .text }.compactMap(\.fontFamily)).filter { !SlideFonts.resolves($0) }
        haul.problem("These fonts aren't on this computer. Install them so the slides look the same.", fonts.sorted())
    }
}

extension ServiceItem {
    /// Takes out steps that play a track that couldn't be brought over.
    mutating func removeTrack(_ id: String) {
        for index in slides.indices {
            slides[index].actions?.removeAll { $0.command == "play_music_track" && $0.arguments["track_id"] == .string(id) }
            if slides[index].actions?.isEmpty == true { slides[index].actions = nil }
        }
    }
}
