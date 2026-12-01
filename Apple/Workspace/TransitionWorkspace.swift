import SwiftUI

/// Operator-only controls shared by the transition workspace and its popovers.
@MainActor
final class TransitionWorkspace: ObservableObject {
    static let shared = TransitionWorkspace(settings: .shared)
    private let settings: TransitionSettings

    init(settings: TransitionSettings) { self.settings = settings }

    enum Panel: String, CaseIterable { case settings, gallery, preview }
    enum Filter: String, CaseIterable { case all, favorites, recent }
    @Published private(set) var target: TransitionEditTarget?
    @Published private(set) var footer = false
    @Published private(set) var channel = TransitionChannel.slide
    @Published private(set) var panel = Panel.gallery
    @Published private(set) var filter = Filter.all
    @Published private(set) var query = ""
    @Published private(set) var started: TimeInterval?
    @Published private(set) var position = 0.0
    @Published private(set) var reversed = false
    @Published private(set) var durationText: String?
    @Published private(set) var namingPreset: TransitionSpec?
    @Published private(set) var favoriteName = ""
    @Published var issue: String?

    func channels(for target: TransitionEditTarget?, in store: StudioStore) -> [TransitionChannel] {
        switch target {
        case .asset: return [.media]
        case .slide(let itemID, let slideID):
            let slide = store.service.items.first { $0.id == itemID }?.slides.first { $0.id == slideID }
            return slide?.hasAssignedMedia == true ? [.slide, .media] : [.slide]
        default: return [.slide, .media]
        }
    }

    func effectiveChannel(in store: StudioStore) -> TransitionChannel {
        let available = channels(for: target, in: store)
        return available.contains(channel) ? channel : available[0]
    }

    func clearDurationDraft() { durationText = nil }

    private var visible: Bool { target != nil || footer || DeskNavigation.shared.destination == .transitions }

    private func currentSpec(in store: StudioStore) throws -> TransitionSpec {
        if let target {
            var fields = target.commandFields
            fields["channel"] = effectiveChannel(in: store).rawValue
            let record = try store.perform("get_transition_override", fields)
            if let value = (record["override"] ?? record["inherited"]) as? JSONRecord { return try PresentationCommands.transitionSpec(value) }
        }
        return settings.spec(for: effectiveChannel(in: store))
    }

    private func canEditSpec(in store: StudioStore) throws -> Bool {
        guard let target else { return true }
        let args = target.commandFields.merging(["channel": effectiveChannel(in: store).rawValue]) { _, new in new }
        return try store.perform("get_transition_override", args)["inherits"] as? Bool == false
    }

    func galleryChoices(for spec: TransitionSpec) -> [TransitionSpec] {
        let presets: [TransitionSpec]
        switch filter {
        case .all:
            let effects = CueTransition.allCases.map { TransitionSpec(kind: $0, duration: spec.duration > 0 ? spec.duration : 0.35).favoriteKey }
            let named = query.isEmpty ? [] : settings.savedFavorites.filter { $0.name != nil && $0.matches(query) }.map(\.spec)
            presets = effects + named.filter { !effects.contains($0) }
        case .favorites: presets = settings.favorites
        case .recent: presets = settings.recent
        }
        return presets.filter { (settings.favorite(for: $0) ?? TransitionFavorite(spec: $0)).matches(query) }
    }

    private var playingSpec = TransitionSpec()

    var progress: Double { started.map { playingSpec.progress(at: ProcessInfo.processInfo.systemUptime - $0) } ?? position }
    var playing: Bool { started != nil && progress < 1 }

    func finishPlayback(startedAt start: TimeInterval) {
        guard started == start else { return }
        started = nil
        position = 1
    }

    func resetPlayback() {
        started = nil
        position = 0
        reversed = false
    }

    func close() {
        issue = nil
        target = nil
        footer = false
        panel = .gallery
        query = ""
        filter = .all
        durationText = nil
        namingPreset = nil
        favoriteName = ""
        resetPlayback()
    }

    func apply(_ name: String, _ args: JSONRecord, to store: StudioStore) {
        do { try store.perform(name, args) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    func register(in store: StudioStore) {
        let channelField = CommandField("channel", "string", "Slide or Media controls.", required: false, choices: TransitionChannel.allCases.map(\.rawValue))
        let scopeField = CommandField("scope", "string", "Workspace defaults, toolbar defaults, or a particular override.", choices: ["workspace", "toolbar", "presentation", "slide", "asset"])
        let idField = CommandField("target_id", "string", "Presentation, slide or asset ID for an override.", required: false)
        let panelField = CommandField("panel", "string", "Settings, effect gallery, or preview.", required: false, choices: Panel.allCases.map(\.rawValue))
        let filterField = CommandField("filter", "string", "Which effects to show.", required: false, choices: Filter.allCases.map(\.rawValue))
        let queryField = CommandField("query", "string", "Search effects and favorite names.", required: false)
        let progressField = CommandField("progress", "number", "Preview position from 0 to 1.", required: false, min: 0, max: 1)
        let result = CommandField.structure([scopeField, idField, channelField, panelField, filterField, queryField, progressField,
                                             CommandField("channels", "array", "Available layers for the open transition target.", items: ["type": "string"]),
                                             CommandField("editable", "boolean", "Whether the visible effect can be edited directly."),
                                             CommandField("issue", "string", "Feedback displayed by the open transition editor.", required: false),
                                             CommandField("duration_text", "string", "Text in the duration field when this effect has an editable duration.", required: false),
                                             CommandField("favorite_name", "string", "Text in the open favorite-name dialog.", required: false),
                                             CommandField("naming_preset", schema: PresentationCommands.transitionSpecSchema, required: false),
                                             CommandField("visible", "boolean", "A transition workspace or popover is open."),
                                             CommandField("playing", "boolean", "The sample is currently playing."),
                                             CommandField("reversed", "boolean", "The sample starts with the second example scene.")])

        let state: () -> JSONRecord = { [weak store, self] in
            var values = target?.commandFields ?? ["scope": footer ? "toolbar" : "workspace"]
            values.merge(["channel": channel.rawValue, "panel": panel.rawValue, "filter": filter.rawValue, "query": query,
                          "progress": progress, "playing": playing, "reversed": reversed,
                          "visible": target != nil || footer || DeskNavigation.shared.destination == .transitions]) { _, new in new }
            values["channels"] = store.map { channels(for: target, in: $0).map(\.rawValue) } ?? []
            let editable = visible && store.map { (try? canEditSpec(in: $0)) == true } == true
            values["editable"] = editable
            if let store { values["channel"] = effectiveChannel(in: store).rawValue }
            if visible { values["issue"] = issue }
            if editable, let store, let spec = try? currentSpec(in: store), spec.kind != .cut {
                values["duration_text"] = durationText ?? spec.duration.formatted(.number.precision(.fractionLength(0...3)))
            }
            if let namingPreset { values["naming_preset"] = namingPreset.record; values["favorite_name"] = favoriteName }
            return values
        }

        func resolveChannel(_ requested: String?, target: TransitionEditTarget?, store: StudioStore) throws -> TransitionChannel {
            let selected = requested.flatMap(TransitionChannel.init(rawValue:)) ?? (target?.isAsset == true ? .media : .slide)
            guard channels(for: target, in: store).contains(selected) else {
                throw StudioError(target?.isAsset == true ? "Choose Media for a media asset." : "This slide has no assigned media.")
            }
            return selected
        }

        store.registerNativeTool(name: "get_transition_view", description: "Read the visible transition editor, gallery filters and sample playback position.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "open_transition_controls", description: "Open the operator’s transition controls for workspace defaults or for a particular presentation, slide or media asset.",
                                 inputs: CommandField.structure([scopeField, idField, channelField, panelField]), outputSchema: result) { [weak store, self] args in
            guard let store else { throw StudioError("Open the operator workspace.") }
            let id = args["target_id"] as? String
            let choice: TransitionEditTarget?
            switch args["scope"] as? String {
            case "presentation":
                guard let item = store.service.items.first(where: { $0.id == id }) else { throw StudioError("Choose an existing presentation.") }
                choice = .presentation(item.id)
            case "slide":
                guard let id, let item = store.service.items.first(where: { $0.slides.contains(where: { $0.id == id }) }) else { throw StudioError("Choose an existing slide.") }
                choice = .slide(item.id, id)
            case "asset":
                guard let asset = store.service.media.first(where: { $0.id == id }) else { throw StudioError("Choose an imported media asset.") }
                choice = .asset(asset.id)
            default:
                guard id == nil else { throw StudioError("Only an override accepts a target ID.") }
                choice = nil
            }
            let next = try resolveChannel(args["channel"] as? String, target: choice, store: store)
            let scope = args["scope"] as? String
            if scope == "workspace" { DeskNavigation.shared.open(.transitions) }
            else if scope == "toolbar" { DeskNavigation.shared.open(.run) }
            close()
            target = choice
            footer = scope == "toolbar"
            channel = next
            panel = (args["panel"] as? String).flatMap(Panel.init(rawValue:)) ?? .gallery
            return state()
        }
        store.registerNativeTool(name: "set_transition_browser", description: "Select the transition channel, show settings, gallery or preview, and filter or search the effect gallery.",
                                 inputs: CommandField.structure([channelField, panelField, filterField, queryField]), outputSchema: result) { [weak store, self] args in
            guard let store, target != nil || footer || DeskNavigation.shared.destination == .transitions else { throw StudioError("Open transition controls first.") }
            if let name = args["channel"] as? String {
                let next = try resolveChannel(name, target: target, store: store)
                if channel != next {
                    channel = next
                    durationText = nil
                    namingPreset = nil
                    resetPlayback()
                }
            }
            if let name = args["panel"] as? String, let choice = Panel(rawValue: name) { panel = choice }
            if let name = args["filter"] as? String, let choice = Filter(rawValue: name) { filter = choice }
            if let text = args["query"] as? String { query = text }
            return state()
        }
        let nameField = CommandField("name", "string", "Text typed into the favorite name field.", required: false)
        let optionalSpec = PresentationCommands.transitionSpecFields.map { CommandField($0.name, schema: $0.schema, required: false) }
        store.registerNativeTool(name: "edit_transition_favorite_name", description: "Open, type into, save or cancel the name dialog for a saved transition favorite. Open accepts an optional effect and duration; defaults to the visible effect.",
                                 inputs: CommandField.structure([CommandField("action", "string", "Name dialog action.", choices: ["open", "edit", "save", "cancel"]), nameField] + optionalSpec), outputSchema: result) { [weak store, self] args in
            guard visible, let store else { throw StudioError("Open transition controls first.") }
            switch args["action"] as? String {
            case "open":
                guard try canEditSpec(in: store) else { throw StudioError("Choose Customize before editing an override favorite.") }
                let spec = args["kind"] == nil && args["duration"] == nil ? try currentSpec(in: store) : try PresentationCommands.transitionSpec(args)
                guard let favorite = settings.favorite(for: spec) else { throw StudioError("Save this transition as a favorite first.") }
                favoriteName = args["name"] as? String ?? favorite.name ?? ""
                namingPreset = favorite.spec
            case "edit", "save":
                guard let namingPreset, settings.favorite(for: namingPreset) != nil else { throw StudioError("Open an existing favorite’s name dialog first.") }
                if let name = args["name"] as? String { favoriteName = name }
                if args["action"] as? String == "save" {
                    var fields = namingPreset.record
                    fields["favorite"] = true
                    fields["name"] = favoriteName
                    try store.perform("set_transition_favorite", fields)
                    self.namingPreset = nil
                }
            default: namingPreset = nil
            }
            return state()
        }
        store.registerNativeTool(name: "edit_transition_duration_field", description: "Type a duration in the open transition controls. Commit applies valid text to the current scope, and cancel restores its value.",
                                 inputs: CommandField.structure([CommandField("action", "string", "Duration field action.", choices: ["edit", "commit", "cancel"]),
                                                                 CommandField("text", "string", "Seconds as displayed on this device.", required: false)]), outputSchema: result) { [weak store, self] args in
            guard visible, let store else { throw StudioError("Open transition controls first.") }
            var spec = try currentSpec(in: store)
            guard spec.kind != .cut else { throw StudioError("Cut is instantaneous.") }
            guard try canEditSpec(in: store) else { throw StudioError("Choose Customize before editing this override.") }
            issue = nil
            if let text = args["text"] as? String { durationText = text }
            switch args["action"] as? String {
            case "edit": break
            case "commit":
                if let text = durationText {
                    guard let duration = try? Double(text, format: .number), (0.1...5).contains(duration) else {
                        durationText = nil
                        let failure = StudioError("Enter a duration between 0.1 and 5 seconds.")
                        issue = failure.localizedDescription
                        throw failure
                    }
                    spec.duration = duration
                    var fields = spec.record
                    fields["channel"] = effectiveChannel(in: store).rawValue
                    if let target { try store.perform("set_transition_override", fields.merging(target.commandFields) { _, new in new }) }
                    else { try store.perform("set_transition", fields) }
                }
                durationText = nil
            default: durationText = nil
            }
            return state()
        }
        store.registerNativeTool(name: "list_visible_transition_effects", description: "List the transition tiles matching the visible gallery’s search and filter in display order.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("effects", "array", "Visible effect tiles.", items: CommandField.structure(PresentationCommands.transitionSpecFields + [CommandField("title", "string", "Visible label."), CommandField("selected", "boolean", "Tile selection state.")]))]), readOnly: true) { [weak store, self] _ in
            guard visible, let store else { throw StudioError("Open transition controls first.") }
            let galleryVisible = panel == .gallery || (panel == .preview && target == nil && !footer)
            guard galleryVisible, try canEditSpec(in: store) else { return ["effects": []] }
            let spec = try currentSpec(in: store)
            let plain = filter == .all && query.isEmpty
            return ["effects": galleryChoices(for: spec).map { choice in
                var fields = choice.record
                fields["title"] = plain ? choice.kind.title : settings.favorite(for: choice)?.name ?? choice.summary
                fields["selected"] = spec.kind == choice.kind && (plain || spec.favoriteKey == choice.favoriteKey)
                return fields
            }]
        }
        store.registerNativeTool(name: "close_transition_controls", description: "Dismiss the transition popover or leave the transition workspace.",
                                 inputs: CommandField.structure([]), outputSchema: result) { [self] _ in
            let leaveWorkspace = target == nil && !footer && DeskNavigation.shared.destination == .transitions
            close()
            if leaveWorkspace { DeskNavigation.shared.open(.run) }
            return state()
        }
        store.registerNativeTool(name: "preview_transition", description: "Play or scrub the transition sample in the operator window. A progress value scrubs to that frame. Omit it to play from the start.",
                                 inputs: CommandField.structure([progressField]), outputSchema: result) { [weak store, self] args in
            guard let store, target != nil || footer || DeskNavigation.shared.destination == .transitions else { throw StudioError("Open transition controls first.") }
            let spec = try currentSpec(in: store)
            panel = .preview
            if let at = args["progress"] as? NSNumber {
                started = nil
                position = at.doubleValue
            } else {
                if progress >= 1 { reversed.toggle() }
                playingSpec = spec
                position = spec.seconds > 0 ? 0 : 1
                started = spec.seconds > 0 ? ProcessInfo.processInfo.systemUptime : nil
            }
            return state()
        }
    }
}

extension TransitionEditTarget {
    fileprivate var isAsset: Bool { if case .asset = self { return true }; return false }

    @MainActor func open(in store: StudioStore) {
        TransitionWorkspace.shared.apply("open_transition_controls", commandFields, to: store)
    }
}
