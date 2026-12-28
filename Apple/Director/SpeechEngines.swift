import AVFoundation
import Combine
import Foundation
import Speech

/// The engines that can hear words for Director. Each runs on this computer only; one that can't is not offered.
enum SpeechEngineKind: String, CaseIterable, Identifiable {
    case automatic, live, classic, nemotron

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .live: "Apple Fast"
        case .classic: "Apple Standard"
        case .nemotron: "NVIDIA Nemotron"
        }
    }

    var detail: String {
        switch self {
        case .automatic: "Uses the fastest one this \(SystemWords.device) has. The best choice for almost everyone."
        case .live: "Gives each word while it is still being said. Needs \(SystemWords.system) 26 or later."
        case .classic: "For an older \(SystemWords.device), or while Apple Fast isn't installed."
        case .nemotron: "Gives words about half a second after they are said, and doesn't change them afterward. English only. Choosing it downloads \(NemotronFiles.size) once, and the best Apple engine listens until it is ready."
        }
    }

    /// Whether this computer can use it at all, downloaded or not.
    var fitsThisComputer: Bool {
        if self == .nemotron { return NemotronFiles.fitsThisComputer }
        if #available(macOS 26, iOS 26, *) { return true }
        return self == .automatic || self == .classic
    }
}

/// What an engine has heard so far. `tail` is the last of the words and may still change; `count` is how many there have
/// been in all.
struct SpeechHeard {
    let tail: [String]
    let count: Int
    /// How many seconds ago each word of the tail was said, where the engine knows. It gives words a second or two after
    /// they are sung, and a slide has to change with the voice and not with the engine.
    var ages: [Double]?
}

/// Turns sound into words. It is given sound as it arrives and says what it heard as soon as it can, correcting itself.
@MainActor
protocol SpeechEngine: AnyObject {
    /// Gets ready to listen, or says why it can't.
    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws
    /// Called on the sound input's own thread.
    nonisolated func hear(_ buffer: AVAudioPCMBuffer)
    /// The words to expect next, for engines that can use them.
    func expect(_ hints: [String])
    func stop()
}

/// Which engine Director uses, remembered on this computer, and whether each is ready.
@MainActor
final class SpeechEngines: ObservableObject {
    static let shared = SpeechEngines()

    enum Readiness: String {
        case ready, needsInstall = "needs_install", installing, unavailable
        var title: String {
            switch self {
            case .ready: "Ready"
            case .needsInstall: "Not installed"
            case .installing: "Installing…"
            case .unavailable: "Not available"
            }
        }
    }

    @Published private(set) var choice: SpeechEngineKind
    @Published private(set) var readiness: [SpeechEngineKind: Readiness] = [:]
    /// NVIDIA Nemotron and Apple Fast both listen, so they can be compared.
    @Published private(set) var compares = false
    @Published private(set) var problem: String?
    /// How much of NVIDIA Nemotron has arrived, from 0 to 1, while it downloads.
    @Published private(set) var downloaded: Double?
    private var download: Task<Void, Error>?
    /// Set when a download is cancelled or fails, so it isn't started again until someone asks.
    private var waitsToBeAsked = false
    private let key = "screens.speechEngine"
    private weak var store: StudioStore?
    private var language: String { store?.showSetup.band.language ?? "en-US" }

    private var settings: AnyCancellable?

    private init() { choice = Self.choice(DirectorSetup(), key) }

    /// What Director's settings say, or what this computer kept before they synced. An engine this computer is too old for
    /// gives way to the best one it has.
    private static func choice(_ setup: DirectorSetup, _ key: String) -> SpeechEngineKind {
        let kind = SpeechEngineKind(rawValue: setup.soundEngine ?? ScreensPreferences.current.string(forKey: key) ?? "") ?? .automatic
        return kind.fitsThisComputer ? kind : .automatic
    }

    /// Keeps to the settings, whoever changed them and wherever they were.
    private func follow(_ store: StudioStore) {
        settings = store.sessionChanges.map { ($0.showSetup.director, $0.showSetup.band.language) }.removeDuplicates { $0 == $1 }.sink { [weak self] setup, _ in
            guard let self else { return }
            let next = Self.choice(setup, self.key)
            if next != self.choice { self.choice = next; self.problem = nil; self.waitsToBeAsked = false }
            if setup.comparesEngines != self.compares { self.compares = setup.comparesEngines; self.waitsToBeAsked = false }
            // Each language has its own files, so which engine is ready can change with it.
            Task { await self.refresh() }
        }
    }

    /// An engine to listen with and whether it was ready. It is part of what a microphone is opened for, so a microphone
    /// is opened again when either changes.
    struct Pick: Equatable {
        let kind: SpeechEngineKind; let state: Readiness
        /// Another engine that hears Director's microphones too, to be compared (EngineComparison).
        var other: SpeechEngineKind?
    }

    /// The engine that listens now: the one chosen, or the best one ready. It is nil until the computer has said which
    /// are ready, a moment after Screens opens, and nothing listens before then.
    var pick: Pick? { Self.pick(choice, readiness, compares: compares) }

    static func pick(_ choice: SpeechEngineKind, _ readiness: [SpeechEngineKind: Readiness], compares: Bool = false) -> Pick? {
        guard !readiness.isEmpty else { return nil }
        // While NVIDIA Nemotron downloads, a service is still heard.
        let chosen = choice == .nemotron && readiness[.nemotron] != .ready ? .automatic : choice
        let kind = chosen != .automatic ? chosen : readiness[.live] == .ready ? .live : .classic
        let other = EngineComparison.engines.contains(kind) ? EngineComparison.engines.first { $0 != kind } : nil
        return Pick(kind: kind, state: readiness[kind] ?? .unavailable, other: compares ? other.flatMap { readiness[$0] == .ready ? $0 : nil } : nil)
    }

    /// Tells whoever keeps a microphone open that another engine should listen.
    var changes: AnyPublisher<Pick?, Never> {
        $choice.combineLatest($readiness, $compares).map { Self.pick($0, $1, compares: $2) }.removeDuplicates().receive(on: RunLoop.main).eraseToAnyPublisher()
    }

    static func make(_ kind: SpeechEngineKind) -> SpeechEngine {
        if kind == .nemotron { return NemotronSpeech() }
        if #available(macOS 26, iOS 26, *), kind == .live { return AppleLiveSpeech() }
        return AppleClassicSpeech()
    }

    func register(in store: StudioStore) {
        self.store = store
        follow(store)
        let kinds = SpeechEngineKind.allCases.map(\.rawValue)
        let state = CommandField.structure([
            CommandField("engine", "string", "The engine chosen on Settings › Director › Sound Engine.", choices: kinds),
            CommandField("in_use", "string", "The engine that listens now, or empty for a moment after Screens opens, until the computer has said which are ready."),
            CommandField("engines", "array", "Each engine with its engine name, title, detail and state: ready, needs_install, installing or unavailable. One that is downloading has progress, from 0 to 1.", items: ["type": "object"]),
            CommandField("issue", "string", "What went wrong last.", required: false)
        ])
        store.registerNativeTool(name: "get_sound_engines", description: "Read the engines that hear words for Director, the guide track and Find Scripture, which is chosen and which are ready. All of them run on this computer and send no sound anywhere.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self] _ in record }
        store.registerNativeAsyncTool(name: "set_sound_engine", description: "Choose the engine that hears words for Director, the guide track and Find Scripture, as Settings › Director › Sound Engine does. Each computer has its own choice; set_director makes the same one, and set_up_computer runs that for another computer.",
                                      inputs: CommandField.structure([CommandField("engine", "string", "The engine.", choices: kinds)]), outputSchema: state) { [self] args in
            guard let kind = SpeechEngineKind(rawValue: args["engine"] as? String ?? ""), kind.fitsThisComputer else { throw StudioError("This \(SystemWords.device) can't use that engine.") }
            try self.store?.perform("set_director", ["sound_engine": kind.rawValue])
            await refresh()
            return record
        }
        store.registerNativeAsyncTool(name: "install_sound_engine", description: "Download what an engine needs, as Install and Download do on Settings › Director › Sound Engine. live is Apple's language files, which \(SystemWords.system) keeps. nemotron is NVIDIA's speech model, \(NemotronFiles.size); it answers at once, and get_sound_engines reads its progress.",
                                      inputs: CommandField.structure([CommandField("engine", "string", "The engine.", choices: [SpeechEngineKind.live.rawValue, SpeechEngineKind.nemotron.rawValue])]), outputSchema: state) { [self] args in
            guard let kind = SpeechEngineKind(rawValue: args["engine"] as? String ?? "") else { throw StudioError("Choose an engine from get_sound_engines.") }
            if kind == .nemotron { try startDownload() } else { try await install(kind) }
            return record
        }
        store.registerNativeTool(name: "cancel_sound_engine_download", description: "Stop downloading NVIDIA Nemotron, as Cancel does on Settings › Director › Sound Engine. Files that already arrived are kept for the next time.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            waitsToBeAsked = true
            download?.cancel()
            return record
        }
        store.registerNativeTool(name: "remove_sound_engine", description: "Take NVIDIA Nemotron's files off this computer, as Remove does on Settings › Director › Sound Engine. If it was the engine chosen, Automatic is chosen. It can be downloaded again.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self] _ in
            guard download == nil else { throw StudioError("NVIDIA Nemotron is downloading. Cancel that first.") }
            if choice == .nemotron { try self.store?.perform("set_director", ["sound_engine": SpeechEngineKind.automatic.rawValue]); choice = .automatic }
            waitsToBeAsked = true
            readiness[.nemotron] = .needsInstall
            NemotronModel.forget()
            try NemotronFiles.remove()
            return record
        }
    }

    private var record: JSONRecord {
        var result: JSONRecord = ["engine": choice.rawValue, "in_use": pick?.kind.rawValue ?? "", "engines": SpeechEngineKind.allCases.filter { $0 != .automatic }.map { (kind: SpeechEngineKind) -> JSONRecord in
            var engine: JSONRecord = ["engine": kind.rawValue, "title": kind.title, "detail": kind.detail, "state": (readiness[kind] ?? .unavailable).rawValue]
            if kind == .nemotron, let downloaded { engine["progress"] = downloaded }
            return engine
        }]
        result["issue"] = problem
        return result
    }

    /// Reads which engines can listen now. The one chosen, here or from another computer, downloads if it isn't here yet.
    func refresh() async {
        var next: [SpeechEngineKind: Readiness] = [:]
        next[.classic] = SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition == true ? .ready : .unavailable
        if #available(macOS 26, iOS 26, *) {
            next[.live] = readiness[.live] == .installing ? .installing : await AppleLiveSpeech.readiness(language: language)
        }
        next[.nemotron] = !NemotronFiles.fitsThisComputer || !NemotronFiles.knows(language) ? .unavailable
            : download != nil ? .installing : NemotronFiles.isComplete ? .ready : .needsInstall
        if next != readiness { readiness = next }
        if choice == .nemotron || compares {
            if next[.nemotron] == .needsInstall, !waitsToBeAsked { try? startDownload() }
            // Loaded before it is needed, because the first time takes a while.
            if next[.nemotron] == .ready { Task { _ = try? await NemotronModel.shared() } }
        } else { NemotronModel.forget() }
    }

    private func startDownload() throws {
        guard NemotronFiles.fitsThisComputer else { throw StudioError("NVIDIA Nemotron needs a \(SystemWords.device) with Apple silicon.") }
        guard download == nil, !NemotronFiles.isComplete else { return }
        waitsToBeAsked = false
        problem = nil
        downloaded = 0
        readiness[.nemotron] = .installing
        let task = Task { try await NemotronFiles.download { [weak self] part in if self?.download != nil { self?.downloaded = part } } }
        download = task
        Task {
            do { try await task.value } catch {
                waitsToBeAsked = true
                if !task.isCancelled { problem = "NVIDIA Nemotron couldn't be downloaded. " + error.localizedDescription }
            }
            download = nil
            downloaded = nil
            await refresh()
        }
    }

    private func install(_ kind: SpeechEngineKind) async throws {
        guard #available(macOS 26, iOS 26, *) else { throw StudioError("That engine needs a newer version of \(SystemWords.system).") }
        readiness[kind] = .installing
        problem = nil
        do {
            try await AppleLiveSpeech.install(language: language)
            readiness[kind] = .ready
        } catch {
            readiness[kind] = .needsInstall
            problem = "The language files couldn't be installed. " + error.localizedDescription
            throw StudioError(problem!)
        }
    }
}

/// Apple's newer speech engine, which gives words while they are being said.
@available(macOS 26, iOS 26, *)
@MainActor
final class AppleLiveSpeech: SpeechEngine {
    /// Hands sound from the input's thread to the engine, in the form it wants.
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var into: AsyncStream<AnalyzerInput>.Continuation?
        private var converter: AVAudioConverter?
        private var format: AVAudioFormat?
        private var given = 0.0
        /// Seconds of sound handed over so far, which is where the engine's own clock is.
        var seconds: Double { lock.withLock { given } }

        func open(_ into: AsyncStream<AnalyzerInput>.Continuation, from: AVAudioFormat, to: AVAudioFormat) {
            lock.withLock {
                self.into = into
                given = 0
                format = to
                converter = from == to ? nil : AVAudioConverter(from: from, to: to)
                // Waiting to fill the converter would hold back the newest sound.
                converter?.primeMethod = .none
            }
        }
        func close() { lock.withLock { into?.finish(); into = nil } }

        func give(_ buffer: AVAudioPCMBuffer) {
            lock.withLock {
                guard let into, let format else { return }
                given += Double(buffer.frameLength) / buffer.format.sampleRate
                guard let converter else { into.yield(AnalyzerInput(buffer: buffer)); return }
                let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate + 16)
                guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
                var given = false
                converter.convert(to: out, error: nil) { _, status in
                    status.pointee = given ? .noDataNow : .haveData
                    defer { given = true }
                    return given ? nil : buffer
                }
                if out.frameLength > 0 { into.yield(AnalyzerInput(buffer: out)) }
            }
        }
    }

    private nonisolated let feed = Feed()
    private var analyzer: SpeechAnalyzer?
    private var reading: Task<Void, Never>?
    /// Words the engine is sure of, then the ones it may still change.
    private var settled: [(text: String, end: Double)] = []
    private var forgotten = 0
    private var last: [String] = []

    private static func live(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
    }
    private static func module(_ language: String) async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable else { return nil }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)).map(live)
    }

    /// The system shares language files between apps, but each app has to claim them before it can use them. Until then
    /// files that are already here look as if they were missing. This downloads nothing.
    private static func claim(_ language: String) async {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return }
        let key = locale.identifier(.bcp47)
        guard await !AssetInventory.reservedLocales.contains(where: { $0.identifier(.bcp47) == key }),
              await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == key }) else { return }
        // Only a few languages can be claimed at once, so one from an earlier choice gives way.
        if await AssetInventory.reservedLocales.count >= AssetInventory.maximumReservedLocales, let old = await AssetInventory.reservedLocales.first { _ = await AssetInventory.release(reservedLocale: old) }
        _ = try? await AssetInventory.reserve(locale: locale)
    }

    static func readiness(language: String) async -> SpeechEngines.Readiness {
        guard let module = await module(language) else { return .unavailable }
        await claim(language)
        return switch await AssetInventory.status(forModules: [module]) {
        case .installed: .ready
        case .downloading: .installing
        case .supported: .needsInstall
        default: .unavailable
        }
    }

    static func install(language: String) async throws {
        guard let module = await module(language) else { throw StudioError("This engine doesn't know \(language).") }
        try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
    }

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        guard let module = await Self.module(language) else { throw StudioError("This engine doesn't know \(language). Choose another in Settings › Director › Sound Engine.") }
        await Self.claim(language)
        guard await AssetInventory.status(forModules: [module]) == .installed else { throw StudioError("Install this engine's language files in Settings › Director › Sound Engine.") }
        guard let wanted = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: format) else { throw StudioError("This engine can't use this sound input.") }
        let (sound, into) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(200))
        // Kept ready between songs, and given time before anything else, because the slide waits for its words.
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        self.analyzer = analyzer
        try await analyzer.prepareToAnalyze(in: wanted)
        feed.open(into, from: format, to: wanted)
        reading = Task { [weak self] in
            do {
                for try await result in module.results { self?.take(result.text, final: result.isFinal, heard) }
            } catch {}
        }
        try await analyzer.start(inputSequence: sound)
    }

    private func take(_ text: AttributedString, final: Bool, _ heard: (SpeechHeard) -> Void) {
        // The words are split as a whole, because a word can be in two parts of the text, and then given their times.
        let words = HeardWords.split(String(text.characters))
        var ends: [Double] = [], letters = 0
        for run in text.runs {
            letters += text[run.range].characters.filter { $0.isLetter || $0.isNumber }.count
            ends += Array(repeating: run.audioTimeRange?.end.seconds ?? ends.last ?? feed.seconds, count: max(0, letters - ends.count))
        }
        var at = 0
        let timed = words.map { word in at += word.count; return (text: word, end: ends.isEmpty ? feed.seconds : ends[min(ends.count, max(1, at)) - 1]) }
        if final {
            settled += timed
            if settled.count > 80 { forgotten += settled.count - 60; settled = Array(settled.suffix(60)) }
        }
        let all = final ? settled : settled + timed, now = feed.seconds
        guard all.map(\.text) != last else { return }
        last = all.map(\.text)
        heard(SpeechHeard(tail: last.suffix(60), count: forgotten + all.count, ages: all.suffix(60).map { max(0, now - $0.end) }))
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { feed.give(buffer) }

    /// This engine can't be told what to expect.
    func expect(_ hints: [String]) {}

    func stop() {
        feed.close()
        reading?.cancel()
        let analyzer = analyzer
        self.analyzer = nil
        Task { await analyzer?.cancelAndFinishNow() }
    }
}

/// Apple's earlier recognizer, kept to this computer. It stops after about a minute, so a fresh one starts every 50 seconds.
@MainActor
final class AppleClassicSpeech: SpeechEngine {
    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        func open(_ next: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { request = next } }
        func give(_ buffer: AVAudioPCMBuffer) { lock.withLock { request?.append(buffer) } }
    }

    private nonisolated let feed = Feed()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var restart: Timer?
    private var hints: [String] = []
    private var before = 0
    private var words: [String] = []
    private var turn = 0

    func start(language: String, hints: [String], format: AVAudioFormat, heard: @escaping (SpeechHeard) -> Void) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else { throw StudioError("Speech recognition doesn't know \(language).") }
        // Sound never leaves this computer, so an engine that would send it to Apple isn't used.
        guard recognizer.supportsOnDeviceRecognition else { throw StudioError("This \(SystemWords.device) can't recognize \(language) by itself. Choose another engine in Settings › Director › Sound Engine.") }
        self.recognizer = recognizer
        self.hints = hints
        begin(heard)
        restart = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in Task { @MainActor in self?.begin(heard) } }
    }

    private func begin(_ heard: @escaping (SpeechHeard) -> Void) {
        task?.cancel()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = Array(hints.prefix(100))
        before += words.count
        words = []
        turn += 1
        let turn = turn
        feed.open(request)
        task = recognizer?.recognitionTask(with: request) { [weak self] result, _ in
            guard let result else { return }
            let words = HeardWords.split(result.bestTranscription.formattedString)
            Task { @MainActor in
                guard let self, self.turn == turn, words != self.words else { return }
                self.words = words
                heard(SpeechHeard(tail: Array(words.suffix(60)), count: self.before + words.count))
            }
        }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { feed.give(buffer) }
    func expect(_ hints: [String]) { self.hints = hints }

    func stop() {
        restart?.invalidate()
        feed.open(nil)
        turn += 1
        task?.cancel()
    }
}

/// Listens to one channel of a sound input and gives its words. Sound is kept only long enough to be recognized.
@MainActor
final class SpeechListener: ObservableObject {
    let key: String
    private let engine = AVAudioEngine()
    private let speech: SpeechEngine
    private let needsApplesPermission: Bool
    private let deviceUID: String
    private let channel: Int
    private let language: String
    private var hints: [String]
    private let heard: (SpeechHeard) -> Void
    private var stopped = false
    private var tapped = false
    /// Runs when the sound input was unplugged or changed its form, which stops an engine, so its owner can listen again.
    var onChange: (() -> Void)?
    private var watcher: NSObjectProtocol?
    /// How loud the input is, for the page's meter.
    let meter = PeakMeter(channels: 1)

    init(key: String, engine: SpeechEngineKind, deviceUID: String, channel: Int, language: String, hints: [String], comparedWith other: SpeechEngineKind? = nil, heard: @escaping (SpeechHeard) -> Void) {
        self.key = key
        self.deviceUID = deviceUID
        self.channel = channel
        self.language = language
        self.hints = hints
        self.heard = heard
        needsApplesPermission = engine != .nemotron || other != nil
        speech = other.map { ComparedSpeech(engine, $0, voice: channel) } ?? SpeechEngines.make(engine)
    }

    func expect(_ hints: [String]) {
        guard hints != self.hints else { return }
        self.hints = hints
        speech.expect(hints)
    }

    /// Asks for the microphone and speech recognition if the operator hasn't been asked, then listens. `report` says
    /// what it is doing, or what is in the way.
    func start(_ report: @escaping (String) -> Void) {
        report("Waiting for permission")
        Task { @MainActor [weak self] in
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
            // Only Apple's engines need Apple's permission for speech recognition.
            let asks = self?.needsApplesPermission ?? false
            if asks, SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                _ = await withCheckedContinuation { continuation in SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) } }
            }
            guard let self, !self.stopped else { return }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return report("Not allowed to hear sound inputs. Allow Screens in Settings › General › Permissions.") }
            guard !asks || SFSpeechRecognizer.authorizationStatus() == .authorized else { return report("Not allowed to use speech recognition. Allow Screens in Settings › General › Permissions.") }
            do {
                try await self.listen()
                if !self.stopped { report("Listening") }
            } catch {
                self.stop()
                report(error.localizedDescription)
            }
        }
    }

    private func listen() async throws {
        #if os(macOS)
        if !deviceUID.isEmpty {
            guard var device = AudioDevices.deviceID(for: deviceUID), let unit = engine.inputNode.audioUnit else { throw StudioError("The sound input is not connected.") }
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        #endif
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0, let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1) else { throw StudioError("The sound input could not be opened.") }
        try await speech.start(language: language, hints: hints, format: mono, heard: heard)
        guard !stopped else { speech.stop(); return }
        let pick = max(0, min(Int(format.channelCount) - 1, channel - 1)), speech = speech, meter = meter
        // Small pieces, so a word reaches the engine as soon as it is said.
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format) { buffer, _ in
            guard let samples = buffer.floatChannelData, let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return }
            copy.frameLength = buffer.frameLength
            let step = buffer.format.isInterleaved ? Int(buffer.format.channelCount) : 1
            let from = buffer.format.isInterleaved ? samples[0] + pick : samples[pick]
            for frame in 0..<Int(buffer.frameLength) { copy.floatChannelData![0][frame] = from[frame * step] }
            meter.record(0, copy.floatChannelData![0], frames: Int(copy.frameLength))
            speech.hear(copy)
        }
        tapped = true
        do { try engine.start() } catch { throw StudioError("The sound input could not be opened.") }
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // Opening an input can also send this. Only a stopped engine needs opening again.
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !self.stopped, !self.engine.isRunning else { return }
                self.onChange?()
            }
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        if let watcher { NotificationCenter.default.removeObserver(watcher) }
        speech.stop()
        if tapped { engine.inputNode.removeTap(onBus: 0) }
        engine.stop()
    }
}
