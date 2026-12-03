import AVFoundation
import Combine
import Foundation
#if os(macOS)
import AudioToolbox
import CoreAudio
#endif

/// Walk-in, offering and after-service music: a playlist played track after track with crossfades, shuffle and
/// looping, through its own audio engine so its level can be metered and faded without touching video sound.
@MainActor
final class MusicPlayer: ObservableObject {
    static let shared = MusicPlayer()

    @Published private(set) var playlistID: String?
    @Published private(set) var trackID: String?
    @Published private(set) var playing = false
    @Published private(set) var levels: (left: Float, right: Float) = (0, 0)
    @Published private(set) var issue: String?

    private let engine = AVAudioEngine()
    private var decks: [Deck] = []
    private var active = 0
    private var order: [String] = []
    private var position = 0
    private var ticker: Timer?
    private var fading: (start: Date, seconds: Double, from: Float)? {
        didSet { if (fading != nil) != fadingOut { fadingOut = fading != nil } }
    }
    /// The music is fading out; the Fade out button flashes until it is silent.
    @Published private(set) var fadingOut = false
    private var fadeIn: (start: Date, seconds: Double)?
    private var crossfading: (start: Date, seconds: Double, outgoing: Int)?
    private weak var store: StudioStore?
    private var lastDevice = ""

    private final class Deck {
        let player = AVAudioPlayerNode()
        let mixer = AVAudioMixerNode()
        var file: AVAudioFile?
        var startedAt: Date?
        var offset = 0.0
        var duration = 0.0
        var level: Float = 1
        var elapsed: Double { (startedAt.map { Date().timeIntervalSince($0) } ?? 0) + offset }
    }

    init() {
        for _ in 0..<2 {
            let deck = Deck()
            engine.attach(deck.player)
            engine.attach(deck.mixer)
            engine.connect(deck.player, to: deck.mixer, format: nil)
            engine.connect(deck.mixer, to: engine.mainMixerNode, format: nil)
            decks.append(deck)
        }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            func peak(_ channel: Int) -> Float {
                guard channel < Int(buffer.format.channelCount), frames > 0 else { return 0 }
                var value: Float = 0
                for frame in stride(from: 0, to: frames, by: 4) { value = max(value, abs(data[channel][frame])) }
                return value
            }
            let left = peak(0), right = buffer.format.channelCount > 1 ? peak(1) : left
            Task { @MainActor in self?.levels = (left, right) }
        }
    }

    private var routing: AudioRouting { store?.showSetup.audio ?? AudioRouting() }
    private var playlist: MusicPlaylist? { store?.showSetup.musicPlaylists.first { $0.id == playlistID } }
    private var currentTrack: MusicTrack? { routing.tracks.first { $0.id == trackID } }

    /// The level the music should sit at: the playlist's volume times the music and main levels, ducked while a video speaks.
    /// The music level while the operator drags the volume slider, heard at once; letting go saves it with
    /// set_audio_routing, so one drag is one step on the Undo list.
    var draggedLevel: Double? {
        // Applied at once: while the mouse is held down on a slider, macOS pauses ordinary timers.
        didSet { if playing, fading == nil, crossfading == nil { decks[active].mixer.outputVolume = targetVolume } }
    }

    private var targetVolume: Float {
        var volume = Float(AudioRouting.loudness(playlist?.volume ?? 0.8) * AudioRouting.loudness(draggedLevel ?? routing.musicLevel) * AudioRouting.loudness(routing.masterLevel))
        if routing.duckMusicForVideo, store?.session.outputs.contains(where: { $0.visibleMedia?.backgroundMedia?.adjustments?.volume != nil }) == true { volume *= 0.3 }
        return volume
    }

    func register(in store: StudioStore) {
        layerObservation = store.rawOutputChanges.sink { [weak self] outputs in
            self?.layerChanged(outputs)
        }
        self.store = store
        let status = CommandField.structure([
            CommandField("playing", "boolean", "Music is playing."), CommandField("playlist_id", "string", "Playlist.", required: false),
            CommandField("track_id", "string", "Track.", required: false), CommandField("track", "string", "Track name.", required: false),
            CommandField("elapsed", "number", "Seconds into the track."), CommandField("duration", "number", "Track length."),
            CommandField("remaining", "number", "Seconds left in the track."), CommandField("paused", "boolean", "A track is loaded but paused."),
            CommandField("fading", "boolean", "The music is fading out."),
            CommandField("next_track", "string", "What plays next.", required: false),
            CommandField("level_left", "number", "Peak level, 0 to 1."), CommandField("level_right", "number", "Peak level, 0 to 1."),
            CommandField("issue", "string", "Why music cannot play.", required: false)
        ])
        store.registerNativeAsyncTool(name: "add_music_files", description: "Add songs or sounds from this Mac to the music library, optionally into a playlist. The files stay where they are; collect_music copies them into the Screens library.",
                                      inputs: CommandField.structure([CommandField("paths", "array", "Full paths of audio files or folders of them.", items: ["type": "string"]),
                                                                      CommandField("playlist_id", "string", "Also add them to this playlist.", required: false)]),
                                      outputSchema: CommandField.structure([CommandField("track_ids", "array", "Tracks added.", items: ["type": "string"])])) { [weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let paths = (args["paths"] as? [String] ?? []).map { ($0 as NSString).expandingTildeInPath }
            let files = Self.audioFiles(in: paths)
            guard !files.isEmpty else { throw StudioError("No audio files were found at those paths.") }
            var tracks: [JSONRecord] = []
            for file in files {
                let asset = AVURLAsset(url: file)
                let duration = (try? await asset.load(.duration).seconds) ?? 0
                var title = file.deletingPathExtension().lastPathComponent
                var artist: String?
                if let metadata = try? await asset.load(.commonMetadata) {
                    for item in metadata {
                        if item.commonKey == .commonKeyTitle, let value = try? await item.load(.stringValue) { title = value }
                        if item.commonKey == .commonKeyArtist, let value = try? await item.load(.stringValue) { artist = value }
                    }
                }
                var record: JSONRecord = ["name": title, "path": file.path, "duration": duration.isFinite ? duration : 0]
                record["artist"] = artist
                tracks.append(record)
            }
            var call: JSONRecord = ["tracks": tracks]
            call["playlist_id"] = args["playlist_id"]
            return try store.perform("register_music_tracks", call)
        }
        store.registerNativeTool(name: "play_music_playlist", description: "Play a music playlist from its first track, or from a chosen track, with its crossfades, shuffle and looping.",
                                 inputs: CommandField.structure([CommandField("playlist_id", "string", "Playlist from list_music."),
                                                                 CommandField("track_id", "string", "Start with this track.", required: false)]), outputSchema: status) { [self] args in
            try play(playlist: args["playlist_id"] as? String ?? "", from: args["track_id"] as? String)
            return statusRecord()
        }
        store.registerNativeTool(name: "play_music_track", description: "Play one track from the music library on its own.",
                                 inputs: CommandField.structure([CommandField("track_id", "string", "Track from list_music.")]), outputSchema: status) { [self] args in
            playlistID = nil
            order = [args["track_id"] as? String ?? ""]
            position = 0
            try start(order[0], crossfade: 0)
            return statusRecord()
        }
        store.registerNativeTool(name: "pause_music", description: "Pause the music where it is.", inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            pause(); return statusRecord()
        }
        store.registerNativeTool(name: "resume_music", description: "Continue paused music.", inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            try resume(); return statusRecord()
        }
        store.registerNativeTool(name: "stop_music", description: "Stop the music at once.", inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            stop(); return statusRecord()
        }
        store.registerNativeTool(name: "fade_out_music", description: "Fade the music out and stop it. Video sound is not touched.",
                                 inputs: CommandField.structure([CommandField("seconds", "number", "Length of the fade. Defaults to 4.", required: false, min: 0, max: 60)]),
                                 outputSchema: status) { [self] args in
            fade(seconds: (args["seconds"] as? NSNumber)?.doubleValue ?? 4); return statusRecord()
        }
        store.registerNativeTool(name: "next_music_track", description: "Crossfade to the next track of the playlist.", inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            try advance(by: 1); return statusRecord()
        }
        store.registerNativeTool(name: "previous_music_track", description: "Go back to the start of the track, or to the previous track of the playlist when the track is in its first 3 seconds, as a player's back button does.", inputs: CommandField.structure([]), outputSchema: status) { [self] _ in
            if elapsed > 3 || order.count <= 1 { try seek(to: 0) } else { try advance(by: -1) }
            return statusRecord()
        }
        store.registerNativeTool(name: "seek_music", description: "Move the playing or paused track to a time, as dragging the music timeline does.",
                                 inputs: CommandField.structure([CommandField("seconds", "number", "Seconds from the start of the track.", min: 0)]), outputSchema: status) { [self] args in
            try seek(to: (args["seconds"] as? NSNumber)?.doubleValue ?? 0); return statusRecord()
        }
        store.registerNativeTool(name: "skip_music", description: "Jump forward or back within the track, as the rewind and fast-forward buttons do (10 seconds each).",
                                 inputs: CommandField.structure([CommandField("seconds", "number", "Seconds to jump. Negative goes back.", min: -600, max: 600)]), outputSchema: status) { [self] args in
            try seek(to: elapsed + ((args["seconds"] as? NSNumber)?.doubleValue ?? 10)); return statusRecord()
        }
        store.registerNativeTool(name: "get_music_status", description: "Read what music is playing, how far along it is, what comes next and the output level.",
                                 inputs: CommandField.structure([]), outputSchema: status, readOnly: true) { [self] _ in statusRecord() }
        store.registerNativeAsyncTool(name: "collect_music", description: "Copy music files kept elsewhere (Downloads, the desktop, a drive) into the Screens library folder and point the tracks at the copies, so the library no longer depends on where they came from. The originals are not moved or deleted.",
                                      inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("copied", "integer", "Files copied.")])) { [weak store] _ in
            guard let store else { throw StudioError("Open Screens first.") }
            let folder = LibraryPaths.music
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var copied = 0
            for track in store.showSetup.audio.tracks where !track.path.hasPrefix(folder.path) && FileManager.default.fileExists(atPath: track.path) {
                let source = URL(fileURLWithPath: track.path)
                var target = folder.appendingPathComponent(source.lastPathComponent)
                var number = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent(source.deletingPathExtension().lastPathComponent + " \(number)").appendingPathExtension(source.pathExtension)
                    number += 1
                }
                try FileManager.default.copyItem(at: source, to: target)
                try store.perform("relink_music_track", ["track_id": track.id, "path": target.path])
                copied += 1
            }
            return ["copied": copied]
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        // Keep ticking while a slider or the timeline is being dragged.
        if let ticker { RunLoop.main.add(ticker, forMode: .common) }
    }

    static func audioFiles(in paths: [String]) -> [URL] {
        let kinds = Set(["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "alac"])
        var result: [URL] = []
        for path in paths {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { continue }
            if directory.boolValue {
                let items = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
                while let url = items?.nextObject() as? URL { if kinds.contains(url.pathExtension.lowercased()) { result.append(url) } }
            } else if kinds.contains((path as NSString).pathExtension.lowercased()) { result.append(URL(fileURLWithPath: path)) }
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    // MARK: Playing

    func play(playlist id: String, from track: String?) throws {
        guard let playlist = store?.showSetup.musicPlaylists.first(where: { $0.id == id }) else { throw StudioError("Choose a playlist from list_music.") }
        let available = playlist.trackIDs.filter { id in routing.tracks.contains { $0.id == id } }
        guard !available.isEmpty else { throw StudioError("Add tracks to \(playlist.name) first.") }
        playlistID = id
        order = playlist.shuffle ? available.shuffled() : available
        if let track, let index = order.firstIndex(of: track) { position = index } else { position = 0 }
        try start(order[position], crossfade: playing ? playlist.crossfade : 0)
    }

    private func start(_ id: String, crossfade: Double) throws {
        guard let track = routing.tracks.first(where: { $0.id == id }) else { throw StudioError("That track is no longer in the music library.") }
        guard FileManager.default.fileExists(atPath: track.path) else { throw StudioError("\(track.name) cannot be found. Use relink_music_track to point it at its file.") }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: track.path))
        try prepareEngine()
        let outgoing = active
        let incoming = crossfade > 0 && decks[outgoing].startedAt != nil ? 1 - active : active
        if incoming == outgoing { decks[outgoing].player.stop() }
        let deck = decks[incoming]
        deck.player.stop()
        deck.file = file
        deck.offset = 0
        deck.duration = Double(file.length) / file.processingFormat.sampleRate
        deck.player.scheduleFile(file, at: nil)
        deck.mixer.outputVolume = crossfade > 0 && incoming != outgoing ? 0 : targetVolume
        deck.player.play()
        deck.startedAt = Date()
        if crossfade > 0, incoming != outgoing { crossfading = (Date(), crossfade, outgoing) }
        active = incoming
        trackID = id
        playing = true
        fading = nil
        issue = nil
        markLayer()
        ShowAutomation.shared.log("music", "Playing " + track.name, ok: true)
    }

    private func prepareEngine() throws {
        #if os(macOS)
        let uid = routing.outputDeviceUID
        if uid != lastDevice {
            engine.stop()
            if !uid.isEmpty, var device = AudioDevices.deviceID(for: uid), let unit = engine.outputNode.audioUnit {
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
            lastDevice = uid
        }
        #endif
        if !engine.isRunning {
            do { try engine.start() } catch {
                issue = "The sound output could not start: " + error.localizedDescription
                throw StudioError(issue!)
            }
        }
    }

    func pause() {
        guard playing else { return }
        for deck in decks where deck.startedAt != nil {
            deck.offset = deck.elapsed
            deck.startedAt = nil
            deck.player.pause()
        }
        playing = false
    }

    func resume() throws {
        guard !playing, trackID != nil else { return }
        try prepareEngine()
        let deck = decks[active]
        deck.player.play()
        deck.startedAt = Date()
        playing = true
        markLayer()
    }

    // MARK: The Audio layer

    /// Music sits on the Audio layer of the displays following the service while it plays, so the layer's button
    /// turns red there, and clearing that layer (its button, Clear All, or a command) stops the music.
    static let layerMark = "music"
    private var layerObservation: AnyCancellable?
    /// The displays whose Audio layer holds the music.
    private var markedIDs = Set<String>()

    private func markLayer() {
        guard let store else { return }
        let ids = store.outputs.filter { $0.displayLook.followsService && $0.channels?.audio != Self.layerMark }.map(\.id)
        if !ids.isEmpty { try? store.markPlayingAudio(Self.layerMark, outputIDs: ids) }
        markedIDs = Set(store.outputs.filter { $0.channels?.audio == Self.layerMark }.map(\.id))
    }

    private func unmarkLayer() {
        markedIDs = []
        guard let store else { return }
        let ids = store.outputs.filter { $0.channels?.audio == Self.layerMark }.map(\.id)
        if !ids.isEmpty { try? store.markPlayingAudio(nil, outputIDs: ids) }
    }

    /// Music is one sound for the whole room, so clearing the Audio layer on any display that has it stops it,
    /// with a short fade, and takes it off the others.
    private func layerChanged(_ outputs: [StudioOutput]) {
        guard playing || trackID != nil, fading == nil, !markedIDs.isEmpty else { return }
        let current = Set(outputs.filter { $0.channels?.audio == Self.layerMark }.map(\.id))
        guard !markedIDs.isSubset(of: current) else { return }
        markedIDs = []
        // Take the music off the other displays once this update has finished, so the change is not overwritten.
        Task { @MainActor [weak self] in self?.unmarkLayer() }
        // Playing music fades out quickly; paused music is simply stopped.
        if playing { fade(seconds: 0.5) } else { stop() }
    }

    func stop() {
        for deck in decks { deck.player.stop(); deck.startedAt = nil; deck.offset = 0 }
        unmarkLayer()
        playing = false
        trackID = nil
        crossfading = nil
        fading = nil
    }

    func fade(seconds: Double) {
        guard playing else { return }
        if seconds <= 0 { stop(); return }
        fading = (Date(), seconds, decks[active].mixer.outputVolume)
    }

    /// Plays the current track from a new point. A crossfade in progress finishes at once.
    func seek(to seconds: Double) throws {
        let deck = decks[active]
        guard trackID != nil, let file = deck.file else { throw StudioError("No music is playing.") }
        if let cross = crossfading {
            decks[cross.outgoing].player.stop()
            decks[cross.outgoing].startedAt = nil
            crossfading = nil
        }
        let target = max(0, min(deck.duration - 0.25, seconds))
        let start = AVAudioFramePosition(target * file.processingFormat.sampleRate)
        deck.player.stop()
        if file.length > start { deck.player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil) }
        deck.offset = target
        deck.startedAt = nil
        if playing {
            try prepareEngine()
            deck.player.play()
            deck.startedAt = Date()
        }
    }

    private func advance(by step: Int) throws {
        guard !order.isEmpty else { throw StudioError("No playlist is playing.") }
        var next = position + step
        if next >= order.count {
            guard playlist?.loop ?? false else { fade(seconds: playlist?.crossfade ?? 2); return }
            if playlist?.shuffle == true { order.shuffle() }
            next = 0
        }
        position = max(0, next)
        try start(order[position], crossfade: playlist?.crossfade ?? 0)
    }

    private func tick() {
        guard playing else { if levels != (0, 0) { levels = (0, 0) }; return }
        let now = Date()
        if let fade = fading {
            let progress = min(1, now.timeIntervalSince(fade.start) / fade.seconds)
            decks[active].mixer.outputVolume = fade.from * Float(1 - progress)
            if progress >= 1 { stop() }
            return
        }
        if let cross = crossfading {
            let progress = Float(min(1, now.timeIntervalSince(cross.start) / cross.seconds))
            decks[active].mixer.outputVolume = targetVolume * progress
            decks[cross.outgoing].mixer.outputVolume = targetVolume * (1 - progress)
            if progress >= 1 {
                decks[cross.outgoing].player.stop()
                decks[cross.outgoing].startedAt = nil
                crossfading = nil
            }
        } else {
            decks[active].mixer.outputVolume = targetVolume
        }
        let deck = decks[active]
        let remaining = deck.duration - deck.elapsed
        let crossfade = playlist?.crossfade ?? 0
        if !order.isEmpty, crossfading == nil, remaining <= max(0.15, crossfade) {
            try? advance(by: 1)
        } else if order.count <= 1, remaining <= 0 {
            if playlist?.loop == true, let id = trackID { try? start(id, crossfade: 0) } else { stop() }
        }
    }

    func statusRecord() -> JSONRecord {
        let deck = decks[active]
        var result: JSONRecord = ["playing": playing, "paused": !playing && trackID != nil, "fading": fadingOut, "elapsed": elapsed, "duration": deck.duration, "remaining": max(0, deck.duration - elapsed),
                                  "level_left": Double(levels.left), "level_right": Double(levels.right)]
        result["playlist_id"] = playlistID
        result["track_id"] = trackID
        result["track"] = currentTrack?.name
        if !order.isEmpty { result["next_track"] = routing.tracks.first { $0.id == order[(position + 1) % order.count] }?.name }
        result["issue"] = issue
        return result
    }

    var elapsed: Double { min(decks[active].elapsed, decks[active].duration) }
    var duration: Double { decks[active].duration }
    var trackName: String? { currentTrack?.name }
}
