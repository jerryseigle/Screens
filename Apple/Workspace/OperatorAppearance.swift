import SwiftUI
import Observation

extension EnvironmentValues {
    @Entry var operatorMotionEnabled = true
}

/// The operator workspace and its MCP tools use the same named colors and dimensions.
@Observable
final class OperatorAppearance {
    static let shared = OperatorAppearance(defaults: ScreensPreferences.current)

    enum Typeface: String, CaseIterable {
        case system, rounded, serif, monospaced
        var design: Font.Design {
            switch self {
            case .system: .default
            case .rounded: .rounded
            case .serif: .serif
            case .monospaced: .monospaced
            }
        }
    }

    #if os(macOS)
    enum TitleFont: String, CaseIterable {
        case avenirNext = "avenir_next"
        case system, rounded

        var label: String {
            switch self {
            case .avenirNext: "Avenir Next"
            case .system: "System"
            case .rounded: "System Rounded"
            }
        }
    }
    #endif

    enum Tone: String, CaseIterable {
        case canvas, panel, header, inset, edge, primary, secondary, quiet, accent, selected, live, next
        case checkerDark = "checker_dark", checkerLight = "checker_light"

        var standard: String {
            switch self {
            case .canvas: "#181B1E"
            case .panel: "#202226"
            case .header: "#26292D"
            case .inset: "#FFFFFF0C"
            case .edge: "#FFFFFF18"
            case .primary: "#EFF0F4"
            case .secondary: "#AFB4BD"
            case .quiet: "#9196A1"
            case .accent: "#82C7F0"
            case .selected: "#314D64"
            case .live: "#FF827B"
            case .next: "#87CBAE"
            case .checkerDark: "#212121"
            case .checkerLight: "#343434"
            }
        }
    }

    enum Dimension: String, CaseIterable {
        case interfaceScale = "interface_scale", serviceWidth = "service_panel_scale", outputWidth = "display_panel_scale"
        case gridMargin = "grid_margin", rowSpacing = "grid_row_spacing", checkerColumns = "checker_columns"
        case insertionSpacing = "slide_insertion_spacing"
        #if os(macOS)
        case toolbarBrandSize = "toolbar_brand_size"
        #endif
        case toolbarClockSize = "toolbar_clock_size"
        var label: String {
            switch self {
            case .interfaceScale: "Interface scale"
            case .serviceWidth: "Service panel width"
            case .outputWidth: "Display panel width"
            case .gridMargin: "Grid side margin"
            case .rowSpacing: "Space between slide rows"
            case .insertionSpacing: "Slide insertion spacing"
            case .checkerColumns: "Transparency squares across"
            #if os(macOS)
            case .toolbarBrandSize: "Toolbar logo and name size"
            #endif
            case .toolbarClockSize: "Toolbar clock size"
            }
        }
        var detail: String {
            switch self {
            case .interfaceScale: "Scale the workspace beneath the system toolbar. 1 is standard."
            case .serviceWidth, .outputWidth: "Scale this panel's standard width when sidebars are visible. 1 is standard."
            case .gridMargin, .rowSpacing: "Spacing in layout points."
            case .insertionSpacing: "Extra gap in points shown between slides while hovering at an insertion point. Use 0 for the insertion line alone."
            case .checkerColumns: "Target number of squares across a transparent slide preview. Smaller numbers make larger squares."
            #if os(macOS)
            case .toolbarBrandSize: "Size of the Screens name in points. The logo scales with it."
            #endif
            case .toolbarClockSize: "Size of the local time in points when the toolbar has room for the clock."
            }
        }
        var standard: Double {
            switch self {
            case .interfaceScale, .serviceWidth, .outputWidth: 1
            case .gridMargin: 12
            case .rowSpacing: 14
            case .insertionSpacing: 12
            case .checkerColumns: 48
            #if os(macOS)
            case .toolbarBrandSize: 19
            #endif
            case .toolbarClockSize: 16
            }
        }
        var range: ClosedRange<Double> {
            switch self {
            case .interfaceScale: 0.8...1.4
            case .serviceWidth, .outputWidth: 0.8...1.25
            case .gridMargin: 0...32
            case .rowSpacing: 0...36
            case .insertionSpacing: 0...24
            case .checkerColumns: 12...100
            #if os(macOS)
            case .toolbarBrandSize: 16...28
            #endif
            case .toolbarClockSize: 14...24
            }
        }
        var step: Double {
            switch self {
            case .interfaceScale, .serviceWidth, .outputWidth: 0.01
            default: 1
            }
        }
    }

    private let defaults: UserDefaults
    private let key = "screens.operatorAppearance.v1"
    private var colors: [String: String]
    private var dimensions: [String: Double]
    private(set) var typeface: Typeface
    private(set) var motionEnabled: Bool
    #if os(macOS)
    private(set) var titleFont: TitleFont
    #endif

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: key)
        motionEnabled = saved?["motion_enabled"] as? Bool ?? true
        typeface = Typeface(rawValue: saved?["typeface"] as? String ?? "") ?? .system
        #if os(macOS)
        titleFont = TitleFont(rawValue: saved?["toolbar_title_font"] as? String ?? "") ?? .avenirNext
        #endif
        colors = (saved?["colors"] as? [String: String] ?? [:]).filter {
            Tone(rawValue: $0.key) != nil && Self.rgba($0.value) != nil
        }
        dimensions = (saved?["dimensions"] as? [String: Double] ?? [:]).filter {
            Dimension(rawValue: $0.key)?.range.contains($0.value) == true
        }
    }

    func hex(_ tone: Tone) -> String { colors[tone.rawValue] ?? tone.standard }
    func number(_ dimension: Dimension) -> Double { dimensions[dimension.rawValue] ?? dimension.standard }

    private static func rgba(_ hex: String) -> UInt32? {
        guard hex.first == "#", hex.count == 7 || hex.count == 9,
              hex.dropFirst().allSatisfy(\.isHexDigit), let parsed = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return hex.count == 7 ? (parsed << 8) | 255 : parsed
    }

    func color(_ tone: Tone) -> Color {
        let value = Self.rgba(hex(tone))!
        return Color(.sRGB, red: Double(value >> 24) / 255, green: Double((value >> 16) & 255) / 255,
                     blue: Double((value >> 8) & 255) / 255, opacity: Double(value & 255) / 255)
    }

    private func appearanceRecord(colors: [String: String], dimensions: [String: Double]) -> JSONRecord {
        var record: JSONRecord = ["typeface": typeface.rawValue, "colors": colors, "dimensions": dimensions,
                                  "motion_enabled": motionEnabled]
        #if os(macOS)
        record["toolbar_title_font"] = titleFont.rawValue
        #endif
        return record
    }

    private func state() -> JSONRecord {
        appearanceRecord(colors: Dictionary(uniqueKeysWithValues: Tone.allCases.map { ($0.rawValue, hex($0)) }),
                         dimensions: Dictionary(uniqueKeysWithValues: Dimension.allCases.map { ($0.rawValue, number($0)) }))
    }

    @MainActor
    func register(in store: StudioStore) {
        func schema(required: Bool) -> JSONRecord {
            let palette = Tone.allCases.map { CommandField($0.rawValue, "string", "Operator color in #RRGGBB or #RRGGBBAA. Default " + $0.standard, required: required) }
            let sizing = Dimension.allCases.map {
                CommandField($0.rawValue, "number", $0.label + ". " + $0.detail + " Default " + String($0.standard),
                             required: required, min: $0.range.lowerBound, max: $0.range.upperBound)
            }
            var fields = [
                CommandField("motion_enabled", "boolean", "Animate operator status indicators and selection changes. Defaults to true. System Reduce Motion takes priority. Audience transitions have their own settings.", required: required),
                CommandField("typeface", "string", "Font design for operator controls. Default system.", required: required, choices: Typeface.allCases.map(\.rawValue)),
                CommandField("colors", schema: CommandField.structure(palette), required: required),
                CommandField("dimensions", schema: CommandField.structure(sizing), required: required)
            ]
            #if os(macOS)
            fields.append(CommandField("toolbar_title_font", "string", "Typeface for the Screens name in the Mac toolbar. Default avenir_next.",
                                       required: required, choices: TitleFont.allCases.map(\.rawValue)))
            #endif
            return CommandField.structure(fields)
        }
        let full = schema(required: true)
        store.registerNativeTool(name: "get_operator_appearance", description: "Read the operator motion preference, fonts, colors and workspace sizing, including the transparency checkerboard.",
                                 inputs: CommandField.structure([]), outputSchema: full, readOnly: true) { [self] _ in state() }
        store.registerNativeTool(name: "set_operator_appearance", description: "Apply the supplied operator motion preference, fonts, colors and dimensions immediately and remember them on this device. Slide designs and audience output are independent.",
                                 inputs: schema(required: false), outputSchema: full) { [self] args in
            let incoming = args["colors"] as? [String: String] ?? [:]
            for (name, hex) in incoming where Self.rgba(hex) == nil { throw StudioError("Use #RRGGBB or #RRGGBBAA for " + name + ".") }
            colors.merge(incoming.mapValues { $0.uppercased() }) { _, new in new }
            dimensions.merge(args["dimensions"] as? [String: Double] ?? [:]) { _, new in new }
            if let name = args["typeface"] as? String, let choice = Typeface(rawValue: name) { typeface = choice }
            if let enabled = args["motion_enabled"] as? Bool { motionEnabled = enabled }
            #if os(macOS)
            if let name = args["toolbar_title_font"] as? String, let font = TitleFont(rawValue: name) { titleFont = font }
            #endif
            defaults.set(appearanceRecord(colors: colors, dimensions: dimensions), forKey: key)
            return state()
        }
        store.registerNativeTool(name: "reset_operator_appearance", description: "Restore the default operator motion preference, fonts, colors and sizing for this device.",
                                 inputs: CommandField.structure([]), outputSchema: full) { [self] _ in
            colors = [:]
            dimensions = [:]
            typeface = .system
            motionEnabled = true
            #if os(macOS)
            titleFont = .avenirNext
            #endif
            defaults.removeObject(forKey: key)
            return state()
        }
    }
}

/// SwiftUI presents the platform color picker; both that picker and MCP commit the same color value.
struct AppearanceDesk: View {
    let store: StudioStore
    let done: () -> Void
    private let appearance = OperatorAppearance.shared
    @Environment(\.self) private var environment

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Appearance", symbol: "paintpalette", done: done)
            Form {
                Toggle("Animate operator controls", isOn: Binding(get: { appearance.motionEnabled }, set: {
                    update(["motion_enabled": $0])
                }))
                Picker("Operator typeface", selection: Binding(get: { appearance.typeface }, set: {
                    update(["typeface": $0.rawValue])
                })) {
                    ForEach(OperatorAppearance.Typeface.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                #if os(macOS)
                Picker("Screens title font", selection: Binding(get: { appearance.titleFont }, set: {
                    update(["toolbar_title_font": $0.rawValue])
                })) {
                    ForEach(OperatorAppearance.TitleFont.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                #endif
                Section("Workspace sizing") {
                    ForEach(OperatorAppearance.Dimension.allCases, id: \.self) { setting in
                        VStack(alignment: .leading) {
                            LabeledContent(setting.label) { Text(appearance.number(setting), format: .number.precision(.fractionLength(0...2))) }
                            Slider(value: Binding(get: { appearance.number(setting) }, set: {
                                update(["dimensions": [setting.rawValue: $0]])
                            }), in: setting.range, step: setting.step).accessibilityLabel(setting.label)
                        }
                    }
                }
                Section("Workspace colors") {
                    ForEach(OperatorAppearance.Tone.allCases, id: \.self) { tone in
                        ColorPicker(tone.rawValue.replacingOccurrences(of: "_", with: " ").capitalized,
                                    selection: Binding(get: { appearance.color(tone) }, set: { color in
                            let rgba = color.resolve(in: environment)
                            func byte(_ component: Float) -> Int { Int((min(1, max(0, component)) * 255).rounded()) }
                            let hex = String(format: "#%02X%02X%02X%02X", byte(rgba.red), byte(rgba.green), byte(rgba.blue), byte(rgba.opacity))
                            update(["colors": [tone.rawValue: hex]])
                        }))
                    }
                }
                Button("Restore default appearance") {
                    do { try store.perform("reset_operator_appearance") } catch { ServiceFiles.shared.issue = error.localizedDescription }
                }
            }.formStyle(.grouped)
        }
    }

    private func update(_ args: JSONRecord) {
        do { try store.perform("set_operator_appearance", args) } catch { ServiceFiles.shared.issue = error.localizedDescription }
    }
}
