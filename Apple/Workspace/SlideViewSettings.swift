import SwiftUI

enum SlideLayout: String, CaseIterable { case automatic, grid, list }

/// Sizes the Run grid from the space available between the operator's sidebars.
struct SlideGridScale {
    static let compactZoom = 0.10
    let available: Double

    private static let narrowestTile = 128.0
    private static let widestGutter = 18.0
    private static let narrowestGutter = 10.0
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
        let gutter = Self.widestGutter + (Self.narrowestGutter - Self.widestGutter) * progress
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
    private let defaults: UserDefaults
    private var currentScale = SlideGridScale(available: 830)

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
    }

    var defaultZoom: Double { currentScale.defaultZoom }

    var isCompact: Bool { fixedWidth.map { $0 < 165 } ?? (sliderPosition(in: currentScale) <= 0.13) }

    func setAvailableWidth(_ width: Double) { currentScale = SlideGridScale(available: width) }

    func sliderPosition(in scale: SlideGridScale) -> Double {
        fixedWidth.map { scale.zoom(forWidth: $0) } ?? zoom ?? scale.defaultZoom
    }

    func register(in store: StudioStore) {
        let layoutField = CommandField("layout", "string", "Grid, list, or automatic for the current device.", required: false,
                                       choices: SlideLayout.allCases.map(\.rawValue))
        let zoomField = CommandField("zoom", "number", "Relative grid zoom from 0 to 1. Each available column count gets equal slider travel. The largest previews are two across.", required: false, min: 0, max: 1)
        let widthField = CommandField("width", "number", "Preferred thumbnail width in points for choosing the column count. Each full row fits the slide pane.", required: false, min: 105, max: 420)
        let inputs = CommandField.structure([layoutField, widthField, zoomField])
        let result = CommandField.structure([layoutField, CommandField("width", "number", "Preferred thumbnail width in points."), zoomField,
                                             CommandField("columns", "integer", "Number of columns at this zoom in the most recently displayed Run grid."),
                                             CommandField("tile_width", "number", "Actual fitted width of each thumbnail in points.")])
        func state() -> JSONRecord {
            let position = sliderPosition(in: currentScale)
            let row = currentScale.row(at: position)
            return ["layout": layout.rawValue, "width": fixedWidth ?? row.tileWidth, "zoom": position,
                    "columns": row.columns, "tile_width": row.tileWidth]
        }
        store.registerNativeTool(name: "get_slide_view", description: "Read slide layout, thumbnail width and grid zoom.",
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
        store.registerNativeTool(name: "set_slide_view", description: "Change the operator's slide layout or resize its previews continuously. Choose either zoom or width.",
                                 inputs: inputs, outputSchema: result) { [self] args in
            guard args["zoom"] == nil || args["width"] == nil else { throw StudioError("Choose either a zoom position or a fixed thumbnail width.") }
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
