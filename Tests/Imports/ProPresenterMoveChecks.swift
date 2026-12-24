import AppKit
import SwiftUI
@testable import Screens

/// Writes protobuf messages by field number, to make ProPresenter files for the checks.
struct Proto {
    var data = Data()
    private mutating func varint(_ value: UInt64) {
        var value = value
        while value > 127 { data.append(UInt8(value & 127 | 128)); value >>= 7 }
        data.append(UInt8(value))
    }
    func int(_ field: Int, _ value: Int) -> Proto { var p = self; p.varint(UInt64(field << 3)); p.varint(UInt64(value)); return p }
    func double(_ field: Int, _ value: Double) -> Proto { var p = self; p.varint(UInt64(field << 3 | 1)); withUnsafeBytes(of: value.bitPattern.littleEndian) { p.data.append(contentsOf: $0) }; return p }
    func float(_ field: Int, _ value: Float) -> Proto { var p = self; p.varint(UInt64(field << 3 | 5)); withUnsafeBytes(of: value.bitPattern.littleEndian) { p.data.append(contentsOf: $0) }; return p }
    func bytes(_ field: Int, _ value: Data) -> Proto { var p = self; p.varint(UInt64(field << 3 | 2)); p.varint(UInt64(value.count)); p.data.append(value); return p }
    func text(_ field: Int, _ value: String) -> Proto { bytes(field, Data(value.utf8)) }
    func message(_ field: Int, _ value: Proto) -> Proto { bytes(field, value.data) }
    func id(_ field: Int, _ value: String) -> Proto { message(field, Proto().text(1, value)) }
    func color(_ field: Int, _ r: Float, _ g: Float, _ b: Float) -> Proto { message(field, Proto().float(1, r).float(2, g).float(3, b).float(4, 1)) }
}

/// Checks Move from ProPresenter against a made-up ProPresenter folder: what comes over, how it looks, moving twice, undo,
/// cancelling, and that ProPresenter's own files never change. Run with Scripts/check-propresenter-move.sh.
/// Given a ProPresenter folder, it moves that one into a throwaway library and says what came over.
@main
@MainActor
struct ProPresenterMoveChecks {
    static func expect(_ condition: Bool, _ message: String) throws { if !condition { throw StudioError(message) } }

    static func main() async throws {
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        // The library folder is given on the command line, so a check never writes to the real one.
        try expect(LibraryPaths.root.path.hasPrefix(folder.path), "The checks need a throwaway library folder.")
        if CommandLine.arguments.count > 4 { return try await move(CommandLine.arguments[4], pictures: folder) }
        let root = folder.appendingPathComponent("ProPresenter")
        try makeFolder(at: root)
        let before = try fingerprint(root)
        let store = StudioStore(storageURL: nil)
        ProPresenterMove.shared.register(in: store)
        ImportCommands.register(in: store)

        let found = try await store.performAsync("find_propresenter", ["path": root.path])
        try expect(found["presentations"] as? Int == 2 && found["playlists"] as? [String] == ["Sunday"] && found["timers"] as? Int == 2, "What ProPresenter has is counted: \(found)")
        let open = store.service, undoable = store.canUndo
        let moved = try await run(store, ["path": root.path])
        try expect(moved["status"] as? String == "finished", "The move finishes: \(moved)")
        let counts = moved["moved"] as? [String: Int] ?? [:]
        try expect(counts["library"] == 2 && counts["playlists"] == 1 && counts["media"] == 2 && counts["themes"] == 1 && counts["overlays"] == 1
                   && counts["stage_layouts"] == 1 && counts["timers"] == 2 && counts["messages"] == 1, "Everything comes over: \(moved)")
        try expect(store.service == open, "The service that is open stays as it was.")

        let song = try store.savedPresentations.first { $0.item.title == "Test Song" }.orThrow("The song is in the library.")
        let item = song.item
        try expect(item.kind == .song && item.slides.map(\.label) == ["Verse 1", "Echo", "Chorus"], "Slides play in the order of ProPresenter's groups: \(item.slides.map(\.label))")
        try expect(item.sections?.map(\.name) == ["Verse 1", "Chorus"] && item.sections?.first?.color == "#0000FF", "Groups become sections with their colors.")
        let names = Dictionary(uniqueKeysWithValues: item.sections!.map { ($0.id, $0.name) })
        try expect(item.arrangements?.first?.sectionIDs.map { names[$0] } == ["Verse 1", "Chorus", "Verse 1"] && item.arrangementID == item.arrangements?.first?.id, "Arrangements keep their order and repeats.")
        try expect(item.songCredits?.ccliNumber == "12345" && item.songCredits?.authors == ["Ann Writer", "Bo Writer"] && item.songCredits?.copyright == "2020 Test Music", "Credits come over: \(String(describing: item.songCredits))")
        let words = try item.slides[0].objects.last.orThrow("The first slide has words.")
        try expect(words.text == "Bright line\nsecond" && words.fontSize == 50 && words.alignment == .center && words.color == "#FF0000", "Words keep their size, color and place: \(words)")
        try expect(words.spans?.first == TextSpan(start: 0, length: 6, bold: true) , "Parts that look different stay different: \(String(describing: words.spans))")
        try expect(abs(words.x - 0.5) < 0.001 && abs(words.width! - 0.5) < 0.001, "A slide of another size is fitted to Screens'.")
        try expect(item.slides[0].objects.first?.elementKind == .ellipse && item.slides[0].objects.first?.color == "#00FF00", "The object ProPresenter lists last is at the back.")
        try expect(item.slides[0].hotKey == "C" && item.slides[2].disabled == true, "Hot keys and disabled slides come over.")
        try expect(item.slides[0].backgroundMediaID == song.media.first?.id && song.media.count == 1, "A slide keeps its media.")
        let timerID = try store.showSetup.timers.first { $0.name == "Walk in" }.orThrow("The timer comes over.").id
        try expect(item.slides[1].actions?.map(\.command) == ["reset_timer", "start_timer"] && item.slides[1].actions?.first?.arguments["timer_id"] == .string(timerID), "A slide still starts its timer.")

        let service = try store.session.archivedServices.orEmpty.first { $0.title == "Sunday" }.orThrow("The playlist becomes a service.")
        try expect(service.items.map(\.title) == ["Test Song", "Test Song", "Lost Song"] && service.items.map(\.section) == ["Worship", "Worship", "Word"], "Playlist headers become sections, and a missing presentation keeps its place: \(service.items.map(\.title))")
        try expect(service.items[0].arrangementID != nil && service.items[1].arrangementID == nil && service.items[2].placeholder == true, "Each playlist item keeps the arrangement chosen for it.")
        try expect(store.showSetup.serviceFolders.first { $0.name == "2026" }?.itemIDs == [service.id], "Playlist folders come over.")
        let countdown = store.showSetup.timers.first { $0.name == "Start time" }
        try expect(countdown?.kind == .countdownToTime && countdown?.targetTime == "17:00", "A countdown to a time keeps the time.")
        try expect(store.showSetup.messages.last?.template == "Parent of {Child}", "Message tokens become blanks: \(String(describing: store.showSetup.messages.last))")
        let stage = store.session.availablePresentationThemes.first { $0.name == "Band stage" }
        try expect(stage?.resolvedGalleryID == ShowGalleries.stage.id && stage?.elements.first?.style?.text("linked_text") == "next_text", "Stage layouts keep their live information.")
        try expect(store.showSetup.sectionsAndLabels.sections.filter { $0.name == "Verse 1" }.count == 1 && store.showSetup.sectionsAndLabels.sections.contains { $0.name == "Tag Special" }, "Only new groups are added.")
        let bin = store.showSetup.mediaFolders.filter { $0.path.hasPrefix(LibraryPaths.media.path) }
        try expect(bin.map(\.name).sorted() == ["Loops", ProPresenterMedia.otherFolder] && FileManager.default.fileExists(atPath: bin[0].path + "/sky.png"), "Media playlists become folders in the Media bin: \(bin.map(\.name))")
        let problems = (moved["problems"] as? [JSONRecord] ?? []).flatMap { $0["names"] as? [String] ?? [] }
        try expect(problems.contains("Lost Song") && problems.contains("gone.mp4"), "What couldn't come over is named: \(problems)")
        try expect(try fingerprint(root) == before, "ProPresenter's files are never changed.")

        let again = try await run(store, ["path": root.path])
        try expect((again["moved"] as? [String: Int] ?? [:]).values.allSatisfy { $0 == 0 } && (again["already_here"] as? Int ?? 0) > 5, "Moving again adds nothing twice: \(again)")
        let changed = try await run(store, ["path": root.path, "bring": ["library"], "replace": true])
        try expect((changed["moved"] as? [String: Int])?["library"] == 2 && store.savedPresentations.filter { $0.item.title == "Test Song" }.count == 1, "Replacing doesn't make copies: \(changed)")
        try store.perform("undo")
        try store.perform("undo")
        try expect(!store.savedPresentations.contains { $0.item.title == "Test Song" } && store.canUndo == undoable, "The whole move is one step to undo.")

        try expect((try? store.perform("cancel_propresenter_move")) == nil, "There is nothing to cancel once it is done.")
        try store.perform("move_from_propresenter", ["path": root.path])
        try store.perform("cancel_propresenter_move")
        let cancelled = try await finish(store)
        try expect(cancelled["status"] as? String == "cancelled" && !store.savedPresentations.contains { $0.item.title == "Test Song" }, "Cancel adds nothing: \(cancelled)")
        try expect((try? store.perform("move_from_propresenter", ["path": folder.appendingPathComponent("Library").path])) == nil, "Another folder is refused.")

        let file = root.appendingPathComponent("Libraries/Default/Test Song.pro").path
        let read = try store.perform("read_propresenter_presentation", ["path": file])["item"] as? JSONRecord
        try expect((read?["sections"] as? [Any])?.count == 2, "One file can be read without bringing it over.")
        let one = try await store.performAsync("import_files", ["paths": [file]])
        try expect(store.service.items.contains { $0.title == "Test Song" && $0.sections?.count == 2 && $0.arrangements?.count == 1 }, "One file can be brought into the service: \(one)")
        print("Verified Move from ProPresenter: slides, sections, arrangements, look, media, playlists, themes, overlays, stage layouts, timers, messages, moving twice, undo and cancel.")
    }

    static func run(_ store: StudioStore, _ args: JSONRecord) async throws -> JSONRecord {
        try store.perform("move_from_propresenter", args)
        return try await finish(store)
    }

    static func finish(_ store: StudioStore) async throws -> JSONRecord {
        for _ in 0..<1200 {
            let state = try store.perform("get_propresenter_move")
            if state["status"] as? String != "moving" { return state }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw StudioError("The move never finished.")
    }

    static func fingerprint(_ root: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted().map { path in
            let facts = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)
            return "\(path) \(facts[.size] ?? 0) \(facts[.modificationDate] ?? "")"
        }
    }

    // MARK: A real folder

    static func move(_ path: String, pictures: URL) async throws {
        let before = try fingerprint(URL(fileURLWithPath: path))
        let store = StudioStore(storageURL: nil)
        ProPresenterMove.shared.register(in: store)
        let start = Date()
        let result = try await run(store, ["path": path])
        print(String(data: try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!, "\nTook", Date().timeIntervalSince(start))
        for entry in store.savedPresentations where entry.sourceServiceID == "import" {
            print(entry.item.title, entry.item.kind.rawValue, entry.item.slides.count, "slides,", entry.item.sections?.map(\.name) ?? [], entry.item.arrangements?.count ?? 0, "arrangements")
            for (index, slide) in entry.item.slides.prefix(3).enumerated() { try await draw(slide, media: entry.media, name: "\(entry.item.title) \(index + 1)", in: pictures) }
        }
        try expect(try fingerprint(URL(fileURLWithPath: path)) == before, "ProPresenter's files are never changed.")
    }

    static func draw(_ slide: StudioSlide, media: [MediaAsset], name: String, in folder: URL) async throws {
        let view = SlideCanvas(slide: slide, media: media.first { $0.id == slide.backgroundMediaID }).environment(\.slideObjectMedia, media).frame(width: 640, height: 360)
        // Images load a moment after the view appears.
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 360), styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 500_000_000)
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.orderOut(nil)
        try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-") + ".png"))
    }

    // MARK: A made-up folder

    static func makeFolder(at root: URL) throws {
        func write(_ data: Data, _ path: String) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        func url(_ path: String) -> Proto { Proto().text(1, URL(fileURLWithPath: "/Volumes/Old Mac/ProPresenter/" + path).absoluteString).message(4, Proto().int(1, 10).text(2, path)) }
        func media(_ path: String, image: Bool = true) -> Proto { Proto().id(1, path).message(2, url(path)).message(image ? 5 : 6, Proto().message(1, Proto())) }
        func action(_ kind: Int) -> Proto { Proto().id(1, UUID().uuidString).int(6, 1).int(9, kind) }
        func bounds(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Proto { Proto().message(1, Proto().double(1, x).double(2, y)).message(2, Proto().double(1, w).double(2, h)) }
        func point(_ x: Double, _ y: Double, _ i: (Double, Double), _ o: (Double, Double)) -> Proto {
            func at(_ p: (Double, Double)) -> Proto { Proto().double(1, p.0).double(2, p.1) }
            return Proto().message(1, at((x, y))).message(2, at(i)).message(3, at(o)).int(4, 1)
        }
        let circle = Proto().int(1, 1).message(2, point(0.5, 0, (0.2, 0), (0.8, 0))).message(2, point(1, 0.5, (1, 0.2), (1, 0.8)))
            .message(2, point(0.5, 1, (0.8, 1), (0.2, 1))).message(2, point(0, 0.5, (0, 0.8), (0, 0.2))).message(3, Proto().int(1, 8))
        let rtf = #"{\rtf1\ansi{\fonttbl\f0\fswiss Helvetica;}{\colortbl;\red255\green0\blue0;}\qc\f0\fs200\cf1\b Bright\b0  line\line second}"#
        // Drawn on a 3840 × 2160 slide.
        func words(_ rtf: String) -> Proto {
            Proto().message(1, Proto().id(1, UUID().uuidString).text(2, "Lyrics").message(3, bounds(960, 540, 1920, 1080)).double(5, 1)
                .message(13, Proto().message(3, Proto().message(1, Proto().text(1, "Helvetica").double(2, 100).text(9, "Helvetica"))).text(5, rtf).int(6, 1))).int(4, 2)
        }
        let dot = Proto().message(1, Proto().id(1, UUID().uuidString).message(3, bounds(100, 100, 400, 400)).double(5, 1).message(8, circle)
            .message(9, Proto().color(1, 0, 1, 0).int(4, 1)))
        func base(_ elements: [Proto]) -> Proto {
            elements.reduce(Proto()) { $0.message(1, $1) }.message(6, Proto().double(1, 3840).double(2, 2160)).id(7, UUID().uuidString)
        }
        func cue(_ id: String, _ actions: [Proto], key: Int = 0, enabled: Bool = true) -> Proto {
            var cue = Proto().id(1, id).message(9, Proto().int(1, key))
            for action in actions { cue = cue.message(10, action) }
            return enabled ? cue.int(12, 1) : cue
        }
        func slide(_ elements: [Proto], label: String? = nil) -> Proto {
            let shown = action(11).message(23, Proto().message(2, Proto().message(1, base(elements))))
            return label.map { shown.message(3, Proto().text(2, $0)) } ?? shown
        }
        let plain = #"{\rtf1\ansi{\fonttbl\f0\fswiss Helvetica;}\qc\f0\fs100 Sing}"#
        func group(_ id: String, _ name: String, _ cues: [String]) -> Proto {
            cues.reduce(Proto().message(1, Proto().id(1, id).text(2, name).color(3, 0, 0, 1))) { $0.id(2, $1) }
        }
        let timer = action(3).message(25, Proto().int(2, 3).message(4, Proto().id(1, "T1").text(2, "Walk in")))
        // The cues are written out of order, as ProPresenter does after a group moves.
        let song = Proto().id(2, "P1").text(3, "Old name").id(10, "A1")
            .message(11, Proto().id(1, "A1").text(2, "Full").id(3, "G1").id(3, "G2").id(3, "G1"))
            .message(12, group("G1", "Verse 1", ["C1", "C2"])).message(12, group("G2", "Chorus", ["C3"]))
            .message(13, cue("C3", [slide([words(plain)])], enabled: false))
            .message(13, cue("C1", [slide([words(rtf), dot]), action(2).message(20, Proto().message(5, media("Media/Assets/sky.png")))], key: 3))
            .message(13, cue("C2", [slide([words(plain)], label: "Echo"), timer]))
            .message(14, Proto().text(1, "Ann Writer, Bo Writer").text(4, "Test Music").int(5, 2020).int(6, 12345))
        try write(song.data, "Libraries/Default/Test Song.pro")
        let gone = action(2).message(20, Proto().message(5, media("Media/Assets/gone.mp4", image: false)))
        try write(Proto().id(2, "P2").text(3, "Notices").message(12, group("G3", "", ["C4"])).message(13, cue("C4", [slide([words(plain)]), gone])).data, "Libraries/Default/Notices.pro")

        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try write(png, "Media/Assets/sky.png")
        try write(png + Data([0]), "Media/Assets/unused.png")

        func item(_ name: String, _ field: Int, _ value: Proto) -> Proto { Proto().id(1, UUID().uuidString).text(2, name).message(field, value) }
        let place = url("Libraries/Default/Test Song.pro")
        let list = Proto().id(1, "L1").text(2, "Sunday").message(13, Proto()
            .message(1, item("Worship", 3, Proto())).message(1, item("Test Song", 4, Proto().message(1, place).id(2, "A1")))
            .message(1, item("Test Song", 4, Proto().message(1, place))).message(1, item("Word", 3, Proto()))
            .message(1, item("Lost Song", 4, Proto().message(1, url("Libraries/Default/Lost Song.pro")))))
        func playlists(_ node: Proto) -> Data { Proto().int(2, 1).message(3, Proto().id(1, "R").text(2, "PLAYLIST").message(12, Proto().message(1, node))).data }
        try write(playlists(Proto().id(1, "F1").text(2, "2026").message(12, Proto().message(1, list))), "Playlists/Library")
        let loop = Proto().id(1, UUID().uuidString).text(2, "sky").message(5, cue("M1", [action(2).message(20, Proto().message(5, media("Media/Assets/sky.png")))]))
        try write(playlists(Proto().id(1, "L2").text(2, "Loops").message(13, Proto().message(1, loop))), "Playlists/Media")

        try write(Proto().message(3, Proto().message(1, base([words(plain)])).text(2, "Lyrics")).data, "Themes/House/Theme")
        try write(Proto().message(2, Proto().id(1, "O1").text(2, "Logo bug").message(10, action(15).message(23, Proto().message(3, Proto().message(1, base([dot])))))).data, "Configuration/Props")
        let next = Proto().message(1, Proto().id(1, "E").text(2, "Next").message(3, bounds(0, 0, 1920, 540)).double(5, 1).message(13, Proto())).int(4, 2).message(6, Proto().message(10, Proto().int(1, 1)))
        try write(Proto().message(2, Proto().id(1, "S1").text(2, "Band stage").message(3, base([next]))).data, "Configuration/Stage")
        try write(Proto().message(3, Proto().id(1, "T1").text(2, "Walk in").message(10, Proto().message(1, Proto().double(1, 300))))
            .message(3, Proto().id(1, "T2").text(2, "Start time").message(10, Proto().message(2, Proto().double(1, 18000).int(2, 1)))).data, "Configuration/Timers")
        try write(Proto().message(2, Proto().id(1, "X1").text(2, "Nursery").text(10, "Parent of ${K1}").message(12, Proto().id(1, "K1").text(5, "Child"))).data, "Configuration/Messages")
        try write(Proto().message(1, Proto().id(1, "G1").text(2, "Verse 1").color(3, 1, 0, 0)).message(1, Proto().id(1, "G9").text(2, "Tag Special").color(3, 1, 0, 0)).data, "Configuration/Groups")
    }
}

private extension Optional {
    func orThrow(_ message: String) throws -> Wrapped { if let self { return self }; throw StudioError(message) }
}
private extension Optional where Wrapped: RangeReplaceableCollection { var orEmpty: Wrapped { self ?? Wrapped() } }
