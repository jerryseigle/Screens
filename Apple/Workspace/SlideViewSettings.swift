import SwiftUI

enum SlideLayout: String, CaseIterable { case automatic, grid, list }

/// Sizes the Run grid from the space available between the operator's sidebars.
struct SlideGridScale {
    static let compactZoom = 0.10
    let available: Double
    let minimumGutter: Double

    private static let narrowestTile = 128.0
    private static let widestGutter = 18.0
    private static let widestInset = 6.0

    private var maximumColumns: Int {
        let room = available - 2 * Self.widestInset + Self.widestGutter
        return max(2, min(5, Int(room / (Self.narrowestTile + Self.widestGutter))))
    }

    var defaultZoom: Double {
        let standardColumns = min(3, maximumColumns)
        return (Double(maximumColumns - standardColumns) + 0.5) / Double(maximumColumns - 1)
    }

    struct Row {
        let columns: Int
        let gutter: Double
        let inset: Double
        let tileWidth: Double
    }

    func row(at zoom: Double) -> Row {
        let bands = maximumColumns - 1
        let position = min(1, max(0, zoom)) * Double(bands)
        let band = min(Int(position), bands - 1)
        return row(columns: maximumColumns - band, progress: position - Double(band))
    }

    private func row(columns: Int, progress: Double) -> Row {
        let inset = Self.widestInset * (1 - progress)
        let gutter = Self.widestGutter + (minimumGutter - Self.widestGutter) * progress
        let tiles = available - 2 * inset - Double(columns - 1) * gutter
        return Row(columns: columns, gutter: gutter, inset: inset, tileWidth: max(1, tiles / Double(columns)))
    }

    func zoom(forWidth width: Double) -> Double {
        let bands = Double(maximumColumns - 1)
        // A requested width between two attainable sizes wraps to the next row layout.
        for columns in stride(from: maximumColumns, through: 2, by: -1) {
            let largest = row(columns: columns, progress: 1).tileWidth
            if width <= largest || columns == 2 {
                let smallest = row(columns: columns, progress: 0).tileWidth
                let progress = min(1, max(0, (width - smallest) / max(1, largest - smallest)))
                let band = Double(maximumColumns - columns)
                let zoom = (band + progress) / bands
                // The boundary itself belongs to the next column count.
                return columns == 2 ? zoom : min(zoom, ((band + 1) / bands).nextDown)
            }
        }
        return 1
    }
}

@MainActor
final class SlideViewSettings: ObservableObject {
    static let shared = SlideViewSettings(defaults: ScreensPreferences.current)
    @Published private(set) var layout: SlideLayout
    @Published private var zoom: Double?
    @Published private var fixedWidth: Double?
    /// Whether the arrangement bar shows above the slides of a presentation.
    @Published private(set) var showsArrangements: Bool
    /// Whether the Flow Editor shows the presentation's words in a column beside the slides.
    @Published private(set) var showsFlowEditor: Bool
    /// Whether the Timeline shows above the slides: the presentation's cues in time with the music.
    @Published private(set) var showsTimeline: Bool
    private let defaults: UserDefaults
    var currentPhoneLayout = false
    private var availableWidth = 830.0
    private var currentScale: SlideGridScale { scale(for: availableWidth) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = SlideLayout(rawValue: defaults.string(forKey: "screens.slideLayout") ?? "") ?? .automatic
        let saved = defaults.object(forKey: "screens.slideGridPosition") as? Double
        let previous = defaults.object(forKey: "screens.slideGridZoom") as? Double
        // The old standard position was 0.44. Keep standard size responsive to the pane.
        let custom = saved ?? (previous == 0.44 ? nil : previous)
        zoom = custom.map { min(1, max(0, $0)) }
            ?? (defaults.bool(forKey: WorkspacePreference.compactSlides.key) ? SlideGridScale.compactZoom : nil)
        fixedWidth = defaults.object(forKey: "screens.slideGridFixedWidth") as? Double
        showsArrangements = defaults.bool(forKey: "screens.showsArrangementBar")
        showsFlowEditor = defaults.bool(forKey: "screens.showsFlowEditor")
        showsTimeline = defaults.bool(forKey: "screens.showsTimeline")
    }

    var defaultZoom: Double { currentScale.defaultZoom }

    var isCompact: Bool { fixedWidth.map { $0 < 165 } ?? (sliderPosition(in: currentScale) <= 0.13) }

    func effectiveLayout(phoneLayout: Bool) -> SlideLayout {
        layout == .automatic ? (phoneLayout ? .list : .grid) : layout
    }

    func scale(for width: Double) -> SlideGridScale {
        SlideGridScale(available: width, minimumGutter: OperatorAppearance.shared.number(.gridGutter))
    }

    func setAvailableWidth(_ width: Double) { availableWidth = width }

    func sliderPosition(in scale: SlideGridScale) -> Double {
        fixedWidth.map { scale.zoom(forWidth: $0) } ?? zoom ?? scale.defaultZoom
    }

    func register(in store: StudioStore, playback settings: PlaybackButtonSettings? = nil) {
        let playback = settings ?? .shared
        let layoutField = CommandField("layout", "string", "Grid, list, or automatic for the current device.", required: false,
                                       choices: SlideLayout.allCases.map(\.rawValue))
        let zoomField = CommandField("zoom", "number", "Relative grid zoom from 0 to 1. Each available column count gets equal slider travel. The largest previews are two across.", required: false, min: 0, max: 1)
        let widthField = CommandField("width", "number", "Preferred thumbnail width in points for choosing the column count. Each full row fits the slide pane.", required: false, min: 105, max: 420)
        let arrangementsField = CommandField("arrangements", "boolean", "Show the arrangement bar above the slides: the song's sections and the arrangement that plays, as the Arrangements button does.", required: false)
        let flowField = CommandField("flow_editor", "boolean", "Show the Flow Editor beside the slides: every slide's words in one column, to edit and to split and join slides, as the Flow Editor button does.", required: false)
        let timelineField = CommandField("timeline", "boolean", "Show the Timeline above the slides: the presentation's slide, media, audio and action cues in time with the music, as the Timeline button does.", required: false)
        let inputs = CommandField.structure([layoutField, widthField, zoomField, arrangementsField, flowField, timelineField])
        let result = CommandField.structure([layoutField, CommandField("width", "number", "Preferred thumbnail width in points."), zoomField,
                                             CommandField("columns", "integer", "Number of columns at this zoom in the most recently displayed Run grid."),
                                             CommandField("tile_width", "number", "Actual fitted width of each thumbnail in points."),
                                             CommandField("column_spacing", "number", "Horizontal gap between thumbnails in this grid, in points."),
                                             CommandField("effective_layout", "string", "Grid or list after adapting the layout preference to the most recent Run workspace.", choices: ["grid", "list"]),
                                             CommandField("arrangements", "boolean", "Whether the arrangement bar shows above the slides."),
                                             CommandField("flow_editor", "boolean", "Whether the Flow Editor shows beside the slides."),
                                             CommandField("timeline", "boolean", "Whether the Timeline shows above the slides."),
                                             CommandField("live_slide_id", "string", "Slide marked Live in Run for the current playback scope, when present.", required: false),
                                             CommandField("live_occurrence", "integer", "Which time the live slide comes in its song's arrangement, when present.", required: false),
                                             CommandField("next_occurrence", "integer", "Which time the next slide comes in its song's arrangement, when present.", required: false),
                                             CommandField("next_slide_id", "string", "Slide marked Next in Run, including an active auto-advance loop.", required: false),
                                             CommandField("live_item_id", "string", "Presentation marked Live in the service sidebar.", required: false),
                                             CommandField("next_item_id", "string", "Presentation marked Next in the service sidebar.", required: false)])
        let state = { [self, weak store] () -> JSONRecord in
            let position = sliderPosition(in: currentScale)
            let row = currentScale.row(at: position)
            var fields: JSONRecord = ["layout": layout.rawValue, "width": fixedWidth ?? row.tileWidth, "zoom": position,
                                      "columns": row.columns, "tile_width": row.tileWidth, "column_spacing": row.gutter,
                                      "effective_layout": effectiveLayout(phoneLayout: currentPhoneLayout).rawValue, "arrangements": showsArrangements,
                                      "flow_editor": showsFlowEditor, "timeline": showsTimeline]
            if let store {
                let cues = CueHighlights(store: store, playback: playback)
                fields["live_slide_id"] = cues.current
                fields["next_slide_id"] = cues.next
                if cues.current != nil { fields["live_occurrence"] = cues.currentOccurrence }
                if cues.next != nil { fields["next_occurrence"] = cues.nextOccurrence }
                fields["live_item_id"] = cues.currentItem
                fields["next_item_id"] = cues.nextItem
            }
            return fields
        }
        store.registerNativeTool(name: "get_slide_view", description: "Read the Run layout, thumbnail sizing, and the slide and presentation IDs marked Live and Next for the current playback scope.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in state() }
        store.registerNativeTool(name: "reset_thumbnail_size", description: "Restore the Run grid's default preview size, which adapts to the available pane width.",
                                 inputs: CommandField.structure([]), outputSchema: result) { [self] _ in
            zoom = nil
            fixedWidth = nil
            for key in ["screens.slideGridFixedWidth", "screens.slideGridPosition", "screens.slideGridZoom", WorkspacePreference.compactSlides.key] {
                defaults.removeObject(forKey: key)
            }
            return state()
        }
        store.registerNativeTool(name: "set_slide_view", description: "Change the operator's slide layout, resize its previews continuously, or show or hide the arrangement bar, the Flow Editor and the Timeline. Choose either zoom or width.",
                                 inputs: inputs, outputSchema: result) { [self] args in
            guard args["zoom"] == nil || args["width"] == nil else { throw StudioError("Choose either a zoom position or a fixed thumbnail width.") }
            if let shown = args["arrangements"] as? Bool {
                showsArrangements = shown
                defaults.set(shown, forKey: "screens.showsArrangementBar")
            }
            if let shown = args["flow_editor"] as? Bool {
                showsFlowEditor = shown
                defaults.set(shown, forKey: "screens.showsFlowEditor")
            }
            if let shown = args["timeline"] as? Bool {
                showsTimeline = shown
                defaults.set(shown, forKey: "screens.showsTimeline")
            }
            if let name = args["layout"] as? String, let choice = SlideLayout(rawValue: name) {
                layout = choice
                defaults.set(name, forKey: "screens.slideLayout")
            }
            if let value = args["zoom"] as? Double {
                fixedWidth = nil
                zoom = value
                defaults.removeObject(forKey: "screens.slideGridFixedWidth")
                defaults.set(value, forKey: "screens.slideGridPosition")
            } else if let value = args["width"] as? Double {
                fixedWidth = value
                defaults.set(value, forKey: "screens.slideGridFixedWidth")
            }
            return state()
        }
    }
}

/// The slides and presentations marked Live and Next in Run, with which time the live and next slides come in
/// their song's arrangement, so the right copy of a repeated chorus is marked.
struct CueHighlights {
    let current: String?
    let next: String?
    let currentOccurrence: Int
    let nextOccurrence: Int
    let currentItem: String?
    let nextItem: String?

    @MainActor
    init(store: StudioStore, playback: PlaybackButtonSettings, here: Bool = false) {
        let session = store.session(here: here)
        let current = playback.currentSlideID(in: store, here: here)
        self.current = current
        currentItem = current.flatMap { id in store.service.items.first { $0.slides.contains { $0.id == id } }?.id }
        nextItem = currentItem.flatMap { store.service.playableItem(after: $0)?.id }
        currentOccurrence = playback.scope == .service ? (session.servicePlayback?.occurrence ?? 1) : 1
        if let timed = Self.nextTimedSlide(in: store, scope: playback.scope, here: here) {
            next = timed
            nextOccurrence = 1
            return
        }
        // Following the service, Next is the slide the Next button will take, in the song's arrangement.
        if playback.scope == .service, current != nil {
            next = try? session.nextServiceSlide(for: "next_slide")
            nextOccurrence = session.nextServiceOccurrence(for: "next_slide") ?? 1
            return
        }
        nextOccurrence = 1
        let ordered = store.service.items.flatMap(\.slides)
        if let current, let index = ordered.firstIndex(where: { $0.id == current }),
           let following = ordered[(index + 1)...].first(where: { !$0.isDisabled }) {
            next = following.id
        } else {
            next = nil
        }
    }

    @MainActor
    private static func nextTimedSlide(in store: StudioStore, scope: PlaybackScope, here: Bool) -> String? {
        let outputs = store.outputs(here: here)
        let targets = scope == .service ? outputs.filter { $0.displayLook.followsService } : [outputs.first { $0.id == store.selectedOutput?.id }].compactMap { $0 }
        for output in targets {
            let takeID: String?
            if scope == .service {
                takeID = store.session(here: here).servicePlayback?.takeID
            } else if let position = output.announcementPlayback, position.serviceID == store.service.id {
                takeID = position.takeID
            } else {
                takeID = output.cue(in: store.service)?.takeID
            }
            guard let takeID else { continue }
            let channel: LiveChannel
            if output.channels?.announcement?.takeID == takeID { channel = .announcement }
            else if output.live?.takeID == takeID { channel = .slide }
            else { continue }
            if output.displayLook.visibleLayers.contains(channel),
               let next = store.nextTimedSlideID(outputID: output.id, channel: channel, here: here) { return next }
        }
        return nil
    }
}
