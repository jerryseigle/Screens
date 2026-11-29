import SwiftUI

extension CueTransition {
    var title: String { rawValue.replacingOccurrences(of: "_", with: " ").capitalized }

    var symbol: String {
        switch self {
        case .cut: "scissors"
        case .dissolve: "circle.lefthalf.filled"
        case .fade: "circle.dashed"
        case .push: "arrow.left.to.line"
        case .reveal: "rectangle.righthalf.inset.filled"
        case .wipe: "rectangle.lefthalf.inset.filled"
        case .fadeBlack: "circle.fill"
        case .fadeGray: "circle.dotted"
        case .fadeWhite: "sun.max.fill"
        case .iris: "camera.aperture"
        case .flip: "arrow.triangle.2.circlepath"
        case .door: "door.sliding.left.hand.open"
        case .doorWipe: "arrow.left.and.right"
        case .squareWipe: "square.inset.filled"
        case .moveIn: "rectangle.portrait.and.arrow.forward"
        case .flyIn: "arrow.down.left"
        case .zoomIn: "plus.magnifyingglass"
        case .randomSquares: "square.grid.3x3.fill"
        case .randomPixels: "circle.grid.3x3.fill"
        case .waveDissolve: "waveform"
        case .kaleidoscopeWipe: "sparkles"
        }
    }
}

extension TransitionSpec {
    var favoriteKey: Self {
        return Self(kind: kind, duration: seconds, direction: direction == kind.defaultDirection ? nil : direction)
    }

    var summary: String {
        if seconds == 0 { return kind.title }
        let origin = direction.map { " · " + $0.rawValue.replacingOccurrences(of: "_", with: " ") } ?? ""
        return "\(kind.title)\(origin) · \(seconds.formatted(.number.precision(.fractionLength(0...2))))s"
    }
}

/// The original preset records contain kind and duration. Adding a name keeps them readable.
struct TransitionFavorite: Codable {
    let kind: CueTransition
    let duration: Double
    let direction: TransitionDirection?
    var name: String?

    init(spec: TransitionSpec, name: String? = nil) {
        kind = spec.kind
        duration = spec.seconds
        direction = spec.favoriteKey.direction
        self.name = name
    }

    var spec: TransitionSpec { TransitionSpec(kind: kind, duration: duration, direction: direction) }

    func matches(_ search: String) -> Bool {
        search.isEmpty || name?.localizedCaseInsensitiveContains(search) == true || spec.summary.localizedCaseInsensitiveContains(search)
    }
}

extension TransitionChannel {
    var title: String { rawValue.capitalized }
    var symbol: String { self == .slide ? "textformat" : "photo" }
    var tint: Color { self == .slide ? Desk.accent : Color(red: 0.77, green: 0.69, blue: 0.95) }
}

@MainActor
final class TransitionSettings: ObservableObject {
    static let shared = TransitionSettings(defaults: ScreensPreferences.current)
    @Published private(set) var slide: TransitionSpec
    @Published private(set) var media: TransitionSpec
    @Published private(set) var savedFavorites: [TransitionFavorite]
    var favorites: [TransitionSpec] { savedFavorites.map(\.spec) }
    @Published private(set) var recent: [TransitionSpec]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func read(_ channel: TransitionChannel) -> TransitionSpec {
            guard let data = defaults.data(forKey: "screens.transition." + channel.rawValue),
                  let spec = try? JSONDecoder().decode(TransitionSpec.self, from: data),
                  (0...5).contains(spec.duration) else { return TransitionSpec() }
            return spec
        }
        slide = read(.slide)
        media = read(.media)
        func presets(_ name: String) -> [TransitionSpec] {
            guard let data = defaults.data(forKey: name),
                  let values = try? JSONDecoder().decode([TransitionSpec].self, from: data) else { return [] }
            return values.filter { (0...5).contains($0.duration) }
        }
        if let data = defaults.data(forKey: "screens.transition.favorites"),
           let saved = try? JSONDecoder().decode([TransitionFavorite].self, from: data) {
            savedFavorites = saved.filter { TransitionSpec.durations.contains($0.duration) }
        } else { savedFavorites = [] }
        recent = presets("screens.transition.recent")
    }

    func spec(for channel: TransitionChannel) -> TransitionSpec { channel == .slide ? slide : media }
    func favorite(for spec: TransitionSpec) -> TransitionFavorite? { savedFavorites.first { $0.spec == spec.favoriteKey } }

    func register(in store: StudioStore) {
        let fields = PresentationCommands.transitionSpecFields
        let schema = CommandField.structure(fields)
        let both = CommandField.structure([CommandField("slide", schema: schema), CommandField("media", schema: schema)])
        func values() throws -> JSONRecord { ["slide": try StudioJSON.dictionary(slide), "media": try StudioJSON.dictionary(media)] }
        store.registerNativeTool(name: "list_transitions", description: "Read the independent live Slide and Media effects and durations.",
                                 inputs: CommandField.structure([]), outputSchema: both, readOnly: true) { _ in try values() }
        store.registerNativeTool(name: "set_transition", description: "Set the effect and duration for subsequent changes on the Slide or Media layer.",
                                 inputs: CommandField.structure([CommandField("channel", "string", "Layer to transition.", choices: TransitionChannel.allCases.map(\.rawValue))] + fields),
                                 outputSchema: both) { [self] args in
            guard let channel = TransitionChannel(rawValue: args["channel"] as? String ?? "") else {
                throw StudioError("Choose a transition and a duration.")
            }
            let spec = try PresentationCommands.transitionSpec(args)
            if spec != self.spec(for: channel) {
                defaults.set(try JSONEncoder().encode(spec), forKey: "screens.transition." + channel.rawValue)
                if channel == .slide { slide = spec } else { media = spec }
                recent.removeAll { $0.kind == spec.kind }
                recent.insert(spec.favoriteKey, at: 0)
                defaults.set(try JSONEncoder().encode(recent), forKey: "screens.transition.recent")
            }
            return try values()
        }
        let nameField = CommandField("name", "string", "Optional favorite name. An empty name restores the effect and duration label.", required: false)
        let presetList = CommandField.structure([
            CommandField("favorites", "array", "Saved effects with their durations and optional names.", items: CommandField.structure(fields + [nameField])),
            CommandField("recent", "array", "Last used duration for each recently changed effect.", items: schema)
        ])
        func presetValues(query: String = "") throws -> JSONRecord {
            ["favorites": try savedFavorites.filter { $0.matches(query) }.map(StudioJSON.dictionary),
             "recent": recent.filter { (favorite(for: $0) ?? TransitionFavorite(spec: $0)).matches(query) }.map(\.record)]
        }
        store.registerNativeTool(name: "list_transition_presets", description: "Read saved and recent transition settings, optionally matching a name, effect or duration.",
                                 inputs: CommandField.structure([CommandField("query", "string", "Search favorite names, effects and durations.", required: false)]),
                                 outputSchema: presetList, readOnly: true) { args in try presetValues(query: args["query"] as? String ?? "") }
        store.registerNativeTool(name: "set_transition_favorite", description: "Save, rename or remove a favorite identified by its effect and duration. Omitting name preserves any saved name.",
                                 inputs: CommandField.structure(fields + [CommandField("favorite", "boolean", "Save this combination."), nameField]), outputSchema: presetList) { [self] args in
            guard let save = args["favorite"] as? Bool else {
                throw StudioError("Choose an effect and duration to save.")
            }
            let preset = try PresentationCommands.transitionSpec(args).favoriteKey
            let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var updated = savedFavorites
            if let index = updated.firstIndex(where: { $0.spec == preset }) {
                if !save { updated.remove(at: index) }
                else if let name { updated[index].name = name.isEmpty ? nil : name }
            } else if save {
                updated.append(TransitionFavorite(spec: preset, name: name?.isEmpty == false ? name : nil))
            }
            defaults.set(try JSONEncoder().encode(updated), forKey: "screens.transition.favorites")
            savedFavorites = updated
            return try presetValues()
        }
    }
}

struct TransitionDesk: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var settings = TransitionSettings.shared
    let done: () -> Void
    @ObservedObject private var workspace = TransitionWorkspace.shared
    private var channel: TransitionChannel { workspace.channel }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Transitions", symbol: "circle.lefthalf.filled", done: done)
            DeskRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Layer", selection: Binding(get: { channel }, set: { workspace.apply("set_transition_browser", ["channel": $0.rawValue], to: store) })) {
                        ForEach(TransitionChannel.allCases) { channel in
                            Label(channel.title, systemImage: channel.symbol).tag(channel)
                        }
                    }.pickerStyle(.segmented)
                    TransitionPreview(store: store, channel: channel, spec: settings.spec(for: channel)).id(channel)
                    TransitionOptions(store: store, channel: channel, offersPreview: false).id(channel)
                        .padding(15).background(Desk.panel, in: RoundedRectangle(cornerRadius: 8))
                }.frame(maxWidth: 580).padding(18).frame(maxWidth: .infinity)
            }
        }.background(Desk.canvas)
    }
}

struct TransitionPreview: View {
    let store: StudioStore
    let channel: TransitionChannel
    let spec: TransitionSpec
    @ObservedObject private var workspace = TransitionWorkspace.shared

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: workspace.started == nil)) { _ in
            let value = workspace.progress
            let reversed = workspace.reversed
            VStack(spacing: 10) {
                Color.black.aspectRatio(16 / 9, contentMode: .fit).overlay {
                    ZStack {
                        if channel == .slide { ThemeBackdrop(theme: .aurora) }
                        if spec.kind == .cut && value < 0.5 {
                            scene(second: reversed)
                        } else {
                            TransitionBlend(kind: spec.kind, progress: value, direction: spec.direction) {
                                scene(second: reversed)
                            } incoming: {
                                scene(second: !reversed)
                            }
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 8)).overlay {
                    GeometryReader { size in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                                scrub(min(1, max(0, Double(drag.location.x / max(size.size.width, 1)))))
                            })
                    }.accessibilityHidden(true)
                }.accessibilityLabel("Transition preview")
                HStack(spacing: 12) {
                    Button {
                        workspace.apply("preview_transition", [:], to: store)
                    } label: { Label("Preview", systemImage: "play.fill") }
                    .buttonStyle(DeskControl())
                    Slider(value: Binding(get: { value }, set: scrub), in: 0...1)
                        .accessibilityLabel("Scrub transition preview")
                }
            }
        }
        .task(id: workspace.started) {
            guard let start = workspace.started else { return }
            do { try await Task.sleep(for: .seconds(max(0, start + spec.seconds - ProcessInfo.processInfo.systemUptime))) }
            catch { return }
            workspace.finishPlayback(startedAt: start)
        }
        .onChange(of: spec) { _, _ in workspace.resetPlayback() }
    }

    private func scrub(_ value: Double) {
        workspace.apply("preview_transition", ["progress": value], to: store)
    }

    @ViewBuilder private func scene(second: Bool) -> some View {
        if channel == .media {
            ThemeBackdrop(theme: second ? .ember : .ocean)
        } else {
            VStack(spacing: 5) {
                Text(second ? "I once was lost" : "Amazing grace")
                    .font(Desk.font(size: 28, weight: .semibold, design: .serif))
                Text(second ? "but now am found" : "how sweet the sound")
                    .font(Desk.font(size: 20, design: .serif))
            }.foregroundStyle(.white).shadow(radius: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
