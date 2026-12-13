import SwiftUI

/// What a display is showing, for live information fills. Set by the views that draw a display.
struct LiveInformation {
    let outputID: String
    /// Inside a live information fill, nested fills draw a placeholder so a slide never draws itself forever.
    var nested = false

    @MainActor static func visibilityFacts(for output: StudioOutput, broadcast: BroadcastCoordinator, inputs: VideoInputs) -> VisibilityFacts {
        VisibilityFacts(outputID: output.id, broadcasting: broadcast.activeForObjectFills,
                        mediaPlaying: output.visibleMedia != nil, inputConnected: inputs.isConnected)
    }
}

extension BroadcastCoordinator {
    var activeForObjectFills: Bool { recording || [.onAir, .warning, .retrying].contains(state) }
}

/// The same resolved source is drawn on the display and described to automation.
private enum LiveFillSource {
    case current(LiveCue?), next(StudioSlide?), preview(StudioOutput?), chords(String), broadcast(Bool), color(String?)

    @MainActor init?(kind: ObjectFillKind, previewID: String?, output: StudioOutput?, store: StudioStore, nashville: Bool = false, here: Bool = false) {
        let current = output?.visibleForeground ?? output?.live
        switch kind {
        case .currentSlide: self = .current(current)
        case .nextSlide:
            let id = CueHighlights(store: store, playback: PlaybackButtonSettings.shared, here: here).next
            self = .next(store.service.items.lazy.compactMap { $0.slides.first { $0.id == id } }.first)
        case .screenPreview:
            self = .preview(store.outputs(here: here).first { $0.id == previewID && $0.id != output?.id })
        case .chordChart:
            // Chords sit above their syllables, in the key the band plays, as letters or Nashville numbers.
            let item = current.flatMap { cue in store.service.items.first { $0.id == cue.itemID } }
            let target = item?.playingKey ?? item?.chartKey
            let shift = item?.chartKey.flatMap { from in target.flatMap { Chords.semitones(from: from, to: $0) } } ?? 0
            let chords = current?.slide.chords ?? ""
            self = .chords(chords.isEmpty ? "" : Chords.chart(chords, semitones: shift, key: target, nashvilleKey: nashville ? (target ?? "C") : nil))
        case .broadcastStatus: self = .broadcast(BroadcastCoordinator.shared.activeForObjectFills)
        case .timecodeStatus: self = .color(TimecodeInput.shared.state.statusColor)
        case .sectionColor, .labelColor:
            // The live slide's section or saved label, as its tile shows it; no color when it has none.
            let item = current.flatMap { cue in store.service.items.first { $0.id == cue.itemID } }
            let slide = current.map { cue in item?.slides.first { $0.id == cue.slide.id } ?? cue.slide }
            if kind == .sectionColor {
                self = .color(slide.flatMap { slide in item?.section(of: slide)?.color })
            } else {
                let label = slide.flatMap { slide in item.map { $0.ownLabel(of: slide) } ?? slide.label }
                self = .color(label.flatMap { store.showSetup.sectionsAndLabels.label(named: $0)?.color })
            }
        default: return nil
        }
    }

    func record(for kind: ObjectFillKind) -> JSONRecord {
        var record: JSONRecord = ["kind": kind.rawValue]
        switch self {
        case .current(let cue): record["slide_id"] = cue?.slide.id
        case .next(let slide): record["slide_id"] = slide?.id
        case .preview(let output): record["output_id"] = output?.id
        case .chords(let chords): record["text"] = chords
        case .broadcast(let active): record["active"] = active
        case .color(let hex): record["color"] = hex
        }
        return record
    }
}

private struct LiveInformationKey: EnvironmentKey { static let defaultValue: LiveInformation? = nil }
extension EnvironmentValues {
    var liveInformation: LiveInformation? {
        get { self[LiveInformationKey.self] }
        set { self[LiveInformationKey.self] = newValue }
    }
}

/// A shape filled with live information: the slide a display is showing, the next slide, another display,
/// the current slide's chords, the color of its section or label, or a color that turns red while the broadcast runs. The editor shows a labeled placeholder.
struct LiveInformationFill: View {
    let kind: ObjectFillKind
    let outputID: String?
    var nashville = false
    @Environment(\.liveInformation) private var live
    @Environment(\.showsThisMac) private var here
    @ObservedObject private var store = ScreensSession.store
    @ObservedObject private var broadcast = BroadcastCoordinator.shared

    var body: some View {
        if kind == .broadcastStatus {
            (broadcast.activeForObjectFills ? Desk.live : Color(white: 0.25))
        } else if kind == .timecodeStatus {
            TimecodeStatusColor()
        } else if let live, !live.nested {
            content(for: live)
                .environment(\.liveInformation, LiveInformation(outputID: live.outputID, nested: true))
        } else {
            ObjectPlaceholder(symbol: symbol, title: title)
        }
    }

    @ViewBuilder private func content(for live: LiveInformation) -> some View {
        let output = store.outputs(here: here).first { $0.id == live.outputID }
        switch LiveFillSource(kind: kind, previewID: outputID, output: output, store: store, nashville: nashville, here: here) {
        case .current(let cue):
            if let cue {
                SlideCanvas(slide: cue.slide, media: cue.backgroundMedia)
                    .environment(\.slideObjectMedia, cue.objectMedia ?? [])
                    .environment(\.mediaPlaybackID, cue.takeID)
            } else { Color.black }
        case .next(let slide):
            if let slide {
                SlideCanvas(slide: slide, media: store.media(for: slide))
                    .environment(\.slideObjectMedia, store.service.media)
            } else { Color.black }
        case .preview(let target):
            if let other = target {
                OutputSurface(output: other, animate: false)
            } else { ObjectPlaceholder(symbol: symbol, title: "Choose another display") }
        case .color(let hex):
            if let hex { Color(slideHex: hex) } else { Color.clear }
        case .chords(let chords):
            Text(chords.isEmpty ? " " : chords)
                .font(.system(size: 200, weight: .semibold, design: .monospaced)).minimumScaleFactor(0.05)
                .foregroundStyle(.white).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(6)
        default:
            Color.clear
        }
    }

    private var symbol: String {
        switch kind {
        case .currentSlide: "rectangle.inset.filled"
        case .nextSlide: "forward.frame"
        case .screenPreview: "display"
        case .chordChart: "music.note.list"
        case .sectionColor: "rectangle.3.group"
        case .labelColor: "tag"
        case .timecodeStatus: "clock.arrow.2.circlepath"
        default: "dot.radiowaves.left.and.right"
        }
    }

    private var title: String {
        switch kind {
        case .currentSlide: "Current slide"
        case .nextSlide: "Next slide"
        case .screenPreview: "Screen preview: " + (store.ownOutputs.first { $0.id == outputID }?.name ?? "choose a display")
        case .chordChart: "Chord chart"
        case .sectionColor: "Section color"
        case .labelColor: "Label color"
        case .timecodeStatus: "Timecode status"
        default: "Broadcast status"
        }
    }
}

extension LiveInformation {
    /// The words a linked box shows on a display right now, worked out as the display draws them, or nil when the box
    /// is not linked to anything that changes.
    @MainActor static func liveWords(_ object: SlideObject, on slide: StudioSlide, output: StudioOutput) -> String? {
        let link = object.styling.choice("linked_text", LinkedText.none)
        if link.isLive { return LiveText.words(link, object: object, outputID: output.id, at: .now) }
        if link == .timer { return LiveText.words(link, object: object, outputID: nil, at: .now) }
        if link != .none { return LinkedTextSource(slideLabel: slide.label).words(for: object) }
        if LiveTokens.hasLive(object.text) { return LiveTokens.resolve(object.text, at: .now) }
        return nil
    }

    @MainActor static func register(in store: StudioStore) {
        let fill = CommandField.structure([
            CommandField("kind", "string", "Live information source.", choices: ObjectFillKind.allCases.filter(\.isLiveInformation).map(\.rawValue)),
            CommandField("slide_id", "string", "Current or next source slide, if available.", required: false),
            CommandField("output_id", "string", "Resolved display for a screen preview, if available.", required: false),
            CommandField("text", "string", "Current chord chart.", required: false),
            CommandField("active", "boolean", "Whether a recording or stream is active.", required: false),
            CommandField("color", "string", "The live slide's section or label color, if it has one.", required: false)
        ])
        let object = CommandField.structure([
            PresentationCommands.objectID, PresentationCommands.slideID,
            CommandField("layer", "string", "Effective output layer, or stage for a stage screen's layout.", choices: ["slide", "announcement", "stage"]),
            CommandField("passes_visibility", "boolean", "The object's Hidden switch and visibility conditions allow it to draw. Opacity, animation and objects drawn above it can still affect its appearance."),
            CommandField("object", schema: PresentationCommands.textSchema),
            CommandField("live_fill", schema: fill, required: false),
            CommandField("live_text", "string", "The words a box linked to live information shows right now, such as the next slide's words, the song section, a clock, a timer, notes or a ticker.", required: false)
        ])
        let result = CommandField.structure([PresentationCommands.outputID,
                                             CommandField("stage_layout_id", "string", "The stage layout a stage screen shows instead of the service.", required: false),
                                             CommandField("objects", "array", "Effective slide and announcement objects in drawing order, or a stage screen's layout objects.", items: object)])
        store.registerNativeTool(name: "get_output_objects",
                                 description: "Inspect objects on a display's current slide and announcement after its Look and theme are applied, or on a stage screen the objects of its stage layout. Read which objects pass their visibility rules, what their live information fills resolve to and the words each linked box shows now (live_text), which is what the band or speaker sees. Use get_output_state for other layers. Reading this does not start playback, a camera or a web page.",
                                 inputs: CommandField.structure([PresentationCommands.outputID]), outputSchema: result, readOnly: true) { [weak store] args in
            guard let store, let output = (store.outputs + store.ownOutputs).first(where: { $0.id == args["output_id"] as? String }) else {
                throw StudioError("Choose an output from list_outputs.")
            }
            let facts = visibilityFacts(for: output, broadcast: .shared, inputs: .shared)
            var records: [JSONRecord] = []
            // A stage screen draws its stage layout instead of the service.
            let stageLayout = output.look?.stageLayoutID.flatMap { id in store.presentationThemes.first { $0.id == id } }
            let layers: [(String, StudioSlide?)] = stageLayout.map { [("stage", $0.editorSlide)] }
                ?? [("slide", output.visibleForeground?.slide), ("announcement", output.channels?.announcement?.slide)]
            for (layer, shown) in layers {
                guard let slide = shown else { continue }
                for object in slide.objects.sorted(by: { $0.z < $1.z }) {
                    var entry: JSONRecord = ["object_id": object.id, "slide_id": slide.id, "layer": layer,
                                             "object": try StudioJSON.dictionary(object),
                                             "passes_visibility": object.passesVisibility(on: slide, facts: facts)]
                    let kind = object.styling.choice("fill_style", ObjectFillKind.none)
                    if object.elementKind != .web, object.elementKind != .line, !object.isOpenPath,
                       !(object.elementKind == .text && object.styling.flag("lines_only")),
                       let source = LiveFillSource(kind: kind, previewID: object.styling.text("fill_output_id"), output: output, store: store) {
                        entry["live_fill"] = source.record(for: kind)
                    }
                    entry["live_text"] = liveWords(object, on: slide, output: output)
                    records.append(entry)
                }
            }
            var result: JSONRecord = ["output_id": output.id, "objects": records]
            result["stage_layout_id"] = stageLayout?.id
            return result
        }
    }
}

/// The Timecode status color fill. It watches timecode on its own, so only these shapes redraw as frames arrive.
private struct TimecodeStatusColor: View {
    @ObservedObject private var timecode = TimecodeInput.shared
    var body: some View { Color(slideHex: timecode.state.statusColor) }
}

extension TimecodeInput.State {
    /// The color a Timecode status fill shows: green while timecode arrives, gray while stopped, orange in error.
    var statusColor: String {
        switch self {
        case .playing: "#4FD6A0"
        case .stopped: "#8E8E93"
        case .error: "#FF9F0A"
        case .notEngaged: "#404040"
        }
    }
}
