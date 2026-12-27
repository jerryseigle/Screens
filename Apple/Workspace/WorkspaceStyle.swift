import SwiftUI

enum Desk {
    static func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
        .system(size: size, weight: weight, design: design ?? OperatorAppearance.shared.typeface.design)
    }

    static var canvas: Color { OperatorAppearance.shared.color(.canvas) }
    static var panel: Color { OperatorAppearance.shared.color(.panel) }
    static var header: Color { OperatorAppearance.shared.color(.header) }
    static var inset: Color { OperatorAppearance.shared.color(.inset) }
    static var edge: Color { OperatorAppearance.shared.color(.edge) }
    static var primary: Color { OperatorAppearance.shared.color(.primary) }
    static var secondary: Color { OperatorAppearance.shared.color(.secondary) }
    static var quiet: Color { OperatorAppearance.shared.color(.quiet) }
    static var accent: Color { OperatorAppearance.shared.color(.accent) }
    static var selected: Color { OperatorAppearance.shared.color(.selected) }
    static var live: Color { OperatorAppearance.shared.color(.live) }
    static var next: Color { OperatorAppearance.shared.color(.next) }
    static var warning: Color { OperatorAppearance.shared.color(.warning) }
    static var guide: Color { OperatorAppearance.shared.color(.guide) }
    static var slideGuide: Color { OperatorAppearance.shared.color(.slideGuide) }
    static var themeGuide: Color { OperatorAppearance.shared.color(.themeGuide) }
    static var spacingGuide: Color { OperatorAppearance.shared.color(.spacingGuide) }

    /// Label color that stays legible on a fill of the given appearance tone.
    static func label(on tone: OperatorAppearance.Tone) -> Color {
        OperatorAppearance.shared.isLight(tone) ? Color(red: 0.04, green: 0.06, blue: 0.09) : .white
    }
    static var onAccent: Color { label(on: .accent) }

    static var usesGlass: Bool { OperatorAppearance.shared.surfaceStyle == .glass }
    static var panelRadius: CGFloat { OperatorAppearance.shared.number(.panelRadius) }
    static var cardRadius: CGFloat { OperatorAppearance.shared.number(.cardRadius) }
    static var slideRadius: CGFloat { OperatorAppearance.shared.number(.slideRadius) }
    static var panelInset: CGFloat { OperatorAppearance.shared.number(.panelInset) }

    static func rounded(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    static var panelShape: RoundedRectangle { rounded(panelRadius) }
    static var cardShape: RoundedRectangle { rounded(cardRadius) }
    static var slideShape: RoundedRectangle { rounded(slideRadius) }
    /// Height of the playback and display bars under the toolbar.
    static var barHeight: CGFloat {
        36
    }
    /// Rows, fields and small controls nested inside a card or panel.
    static var controlShape: RoundedRectangle { rounded(min(8, max(cardRadius - 4, 0))) }
}

struct DeskRule: View {
    var vertical = false
    var body: some View {
        if vertical { Rectangle().fill(Desk.edge).frame(width: 1) }
        else { Rectangle().fill(Desk.edge).frame(height: 1) }
    }
}

struct SectionCaption: View {
    let label: String
    var body: some View {
        Text(label.uppercased())
            .font(Desk.font(size: 10.5, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(Desk.quiet)
    }
}

struct ScreenMark: View {
    var width: CGFloat = 28

    var body: some View {
        let scale = width / 28
        ZStack {
            RoundedRectangle(cornerRadius: 3.5 * scale, style: .continuous)
                .strokeBorder(Desk.accent.opacity(0.55), lineWidth: 1.8 * scale)
                .frame(width: 21 * scale, height: 15 * scale)
                .offset(x: -3.5 * scale, y: -3 * scale)
            RoundedRectangle(cornerRadius: 3.5 * scale, style: .continuous)
                .fill(Desk.accent.gradient)
                .frame(width: 21 * scale, height: 15 * scale)
                .offset(x: 3.5 * scale, y: 3 * scale)
        }
        .frame(width: width, height: 22 * scale)
        .accessibilityHidden(true)
    }
}

// MARK: - Surfaces

/// Liquid Glass where the system provides it and the operator has chosen it; an opaque panel otherwise.
private struct DeskGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive = false

    func body(content: Content) -> some View {
        if #available(macOS 26, iOS 26, *), Desk.usesGlass {
            content.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            content
                .background(tint ?? Desk.panel, in: shape)
                .overlay { shape.strokeBorder(Desk.edge, lineWidth: 1).allowsHitTesting(false) }
        }
    }
}

extension View {
    /// The floating control layer: bars and clusters that sit above slides and media.
    func deskGlass(in shape: some InsettableShape = Capsule(), tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(DeskGlassSurface(shape: shape, tint: tint, interactive: interactive))
    }

    /// A sidebar or inspector that floats beside the slide workspace.
    func deskPanel() -> some View {
        clipShape(Desk.panelShape)
            .deskGlass(in: Desk.panelShape)
            .shadow(color: .black.opacity(Desk.usesGlass ? 0 : 0.28), radius: 14, y: 6)
    }

    /// A group of related settings in the content layer.
    func deskCard(padding: CGFloat = 16, highlight: Color? = nil) -> some View {
        modifier(DeskCard(padding: padding, highlight: highlight))
    }

    /// The rounded frame around a slide, media or output preview.
    func deskPreviewFrame(ring: Color? = nil, emphasized: Bool = false, radius: CGFloat? = nil) -> some View {
        modifier(DeskPreviewFrame(ring: ring, emphasized: emphasized, radius: radius ?? Desk.slideRadius))
    }

    func deskIcon(_ text: String) -> some View { self.accessibilityLabel(text).help(text) }
}

private struct DeskPreviewFrame: ViewModifier {
    let ring: Color?
    let emphasized: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = Desk.rounded(radius)
        content
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(ring ?? .white.opacity(0.10), lineWidth: emphasized ? 2.5 : 1)
                    .operatorFeedback(for: ring)
                    .allowsHitTesting(false)
            }
            .shadow(color: emphasized ? (ring ?? .black).opacity(0.38) : .black.opacity(0.30),
                    radius: emphasized ? 9 : 5, y: emphasized ? 0 : 2)
    }
}

/// Neighboring glass controls share one sampling region so they blend and render together.
struct DeskGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26, iOS 26, *), Desk.usesGlass {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

/// The label of a pull-down menu drawn as a glass capsule. Use with a borderless menu and a hidden indicator.
struct DeskMenuLabel: View {
    let title: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol) }
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").font(Desk.font(size: 8.5, weight: .bold)).foregroundStyle(Desk.secondary)
        }
        .font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary)
        .padding(.horizontal, 12).frame(minHeight: 28)
        .contentShape(Capsule())
        .deskGlass(in: Capsule(), interactive: true)
    }
}

/// The window backdrop gives glass panels and controls something to refract.
struct DeskBackdrop: View {
    var body: some View {
        let glow = OperatorAppearance.shared.number(.backdropGlow)
        ZStack {
            Desk.canvas
            if glow > 0 {
                RadialGradient(colors: [Desk.accent.opacity(0.20 * glow), .clear],
                               center: UnitPoint(x: 0.12, y: -0.08), startRadius: 0, endRadius: 640)
                RadialGradient(colors: [Desk.accent.opacity(0.10 * glow), .clear],
                               center: UnitPoint(x: 1.0, y: 0), startRadius: 0, endRadius: 520)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Controls

/// A labeled push button. Floating buttons sit on the glass control layer; others belong to the content they act on.
struct DeskControl: PrimitiveButtonStyle {
    var primary = false
    var floating = false

    func makeBody(configuration: Configuration) -> some View {
        DeskControlBody(configuration: configuration, primary: primary, floating: floating)
    }
}

private struct DeskControlBody: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let primary: Bool
    let floating: Bool

    private var minimumHeight: CGFloat {
        return 28
    }

    var body: some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .font(Desk.font(size: 12, weight: .semibold))
                .foregroundStyle(primary ? Desk.onAccent : configuration.role == .destructive ? Desk.live : Desk.primary)
                .lineLimit(1)
        }
        .buttonStyle(DeskCapsule(surface: primary ? .accent : floating ? .glass : .content, minimumHeight: minimumHeight))
    }
}

/// The system's bordered and glass button styles take on the workspace tint whenever the window is active,
/// which would make every button look like the main action. These capsules keep one appearance.
private struct DeskCapsule: ButtonStyle {
    enum Surface { case accent, glass, content }
    let surface: Surface
    let minimumHeight: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        DeskCapsuleBody(configuration: configuration, surface: surface, minimumHeight: minimumHeight)
    }
}

private struct DeskCapsuleBody: View {
    let configuration: ButtonStyleConfiguration
    let surface: DeskCapsule.Surface
    let minimumHeight: CGFloat
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let pressed = configuration.isPressed
        let label = configuration.label
            .padding(.horizontal, 12).frame(minHeight: minimumHeight)
            .contentShape(Capsule())
        Group {
            switch surface {
            case .accent:
                label.background(Desk.accent.gradient, in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 1).blendMode(.plusLighter).allowsHitTesting(false) }
                    .brightness(pressed ? -0.08 : hovering && enabled ? 0.04 : 0)
                    .saturation(enabled ? 1 : 0.35)
            case .glass:
                label.deskGlass(in: Capsule(), interactive: true)
            case .content:
                label.background(.white.opacity(pressed ? 0.17 : hovering && enabled ? 0.13 : 0.09), in: Capsule())
                    .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
            }
        }
        .opacity(enabled ? 1 : 0.5)
        .onHover { hovering = $0 }
    }
}

/// An icon-only button that shows its bounds on hover and while pressed.
struct DeskIconButton: ButtonStyle {
    var size: CGFloat = 28
    var tint: Color?
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        DeskIconButtonBody(configuration: configuration, size: size, tint: tint, active: active)
    }
}

private struct DeskIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let tint: Color?
    let active: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    private var side: CGFloat {
        return size
    }

    var body: some View {
        let fill: Color = configuration.isPressed ? .white.opacity(0.16)
            : active ? Desk.selected : hovering && enabled ? .white.opacity(0.09) : .clear
        configuration.label
            .font(Desk.font(size: 13, weight: .medium))
            .foregroundStyle(enabled ? (tint ?? (active ? Desk.accent : Desk.secondary)) : Desk.quiet.opacity(0.5))
            .frame(minWidth: side, minHeight: side)
            .background(fill, in: Desk.rounded(min(8, side / 3.5)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .operatorFeedback(for: hovering)
    }
}

/// A row or tile that responds to the pointer without changing its own layout.
struct DeskRowButton: ButtonStyle {
    var selected = false
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        DeskRowButtonBody(configuration: configuration, selected: selected, radius: radius)
    }
}

private struct DeskRowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let radius: CGFloat
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let fill: Color = selected ? Desk.selected
            : configuration.isPressed ? .white.opacity(0.12) : hovering && enabled ? .white.opacity(0.06) : .clear
        configuration.label
            .background { Desk.rounded(radius).fill(fill).operatorFeedback(for: selected) }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// A slide, media or theme preview that lifts under the pointer and settles when pressed.
struct DeskTileButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        DeskTileButtonBody(configuration: configuration)
    }
}

private struct DeskTileButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .brightness(hovering && !configuration.isPressed ? 0.045 : 0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .onHover { hovering = $0 }
            .animation(motionEnabled ? .easeOut(duration: 0.14) : nil, value: hovering)
            .animation(motionEnabled ? .easeOut(duration: 0.10) : nil, value: configuration.isPressed)
    }
}

/// One choice in a compact switcher such as Service and Library. Inside the Settings window it follows the system's
/// colors and is a size larger, as tabs at the top of a System Settings page are.
struct DeskTab: View {
    let title: String
    var symbol: String?
    let active: Bool
    /// Where room is short a tab can show only its symbol, with its name when pointed at.
    var showsTitle = true
    var identifier: String?
    let action: () -> Void
    @Environment(\.inSettingsWindow) private var inSettings

    var body: some View {
        if inSettings { settingsBody } else { deskBody }
    }

    private var settingsBody: some View {
        Button(action: action) {
            Text(title).lineLimit(1)
                .font(.system(size: 13, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 22)
                .frame(minWidth: 96, minHeight: 28)
                .background {
                    if active {
                        Capsule().fill(Color.primary.opacity(0.11))
                            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 1) }
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier ?? title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var deskBody: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(Desk.font(size: 11, weight: .medium)) }
                if showsTitle || symbol == nil { Text(title).lineLimit(1) }
            }
            .font(Desk.font(size: 12, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? Desk.primary : Desk.secondary)
            .padding(.horizontal, 11)
            .frame(height: 24)
            .background {
                Capsule().fill(.white.opacity(active ? 0.14 : 0))
                    .operatorFeedback(for: active)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(showsTitle ? "" : title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier ?? title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The capsule behind a row of DeskTab choices, in system colors inside the Settings window.
private struct DeskTabTrack: ViewModifier {
    @Environment(\.inSettingsWindow) private var inSettings

    func body(content: Content) -> some View {
        if inSettings {
            content.padding(3).background(Color.primary.opacity(0.05), in: Capsule())
        } else {
            content.padding(3).background(.white.opacity(0.06), in: Capsule())
                .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.6), lineWidth: 1).allowsHitTesting(false) }
        }
    }
}

extension View {
    /// The track behind a row of DeskTab choices.
    func deskTabTrack() -> some View { modifier(DeskTabTrack()) }

    /// A search or entry row inside a panel.
    func deskField() -> some View {
        padding(.horizontal, 9).frame(minHeight: 28)
            .background(.white.opacity(0.07), in: Desk.controlShape)
            .overlay { Desk.controlShape.strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
    }
}

struct DeskSearchField: View {
    let prompt: String
    @Binding var text: String
    var onSubmit: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Desk.quiet)
            TextField(prompt, text: $text).textFieldStyle(.plain).onSubmit { onSubmit?() }
        }
        .font(Desk.font(size: 12))
        .deskField()
    }
}

/// A short status readout such as Live, Next or Connected.
struct DeskPill: View {
    let text: String
    let color: Color
    var filled = false
    var label: Color?

    var body: some View {
        HStack(spacing: 4) {
            if !filled { Circle().fill(color).frame(width: 5, height: 5) }
            Text(text).font(Desk.font(size: 9.5, weight: .bold)).tracking(0.5).lineLimit(1).textCase(.uppercase)
        }
        .foregroundStyle(filled ? (label ?? .white) : color)
        .padding(.horizontal, filled ? 6 : 0).padding(.vertical, filled ? 2.5 : 0)
        .background { if filled { Capsule().fill(color) } }
        .fixedSize()
    }
}

/// A symbol on a tinted tile, used to introduce a workspace or a connection.
struct DeskSymbolTile: View {
    let symbol: String
    var tint: Color = Desk.accent
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(Desk.font(size: size * 0.44, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: Desk.rounded(size * 0.28))
            .overlay { Desk.rounded(size * 0.28).strokeBorder(tint.opacity(0.22), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

func itemSymbol(_ kind: ItemKind) -> String {
    switch kind {
    case .song: return "music.note"
    case .scripture: return "book"
    case .announcement: return "rectangle.on.rectangle"
    case .message: return "microphone"
    }
}

func itemTint(_ kind: ItemKind) -> Color {
    switch kind {
    case .song: return Color(red: 0.69, green: 0.63, blue: 1.0)
    case .scripture: return Desk.next
    case .announcement: return Desk.accent
    case .message: return Color(red: 1.0, green: 0.72, blue: 0.38)
    }
}

typealias DeskRun = (_ command: String, _ arguments: [String: Any]) -> Void

enum DeskSheet: Identifiable {
    case addItem, editItem(ServiceItem), renameService, newService, addSlide(ServiceItem), editSlide(StudioSlide)
    case saveLook, renameLook(DisplayLookPreset)
    var commandFields: JSONRecord {
        switch self {
        case .addItem: ["form": "add_item"]
        case .editItem(let item): ["form": "edit_item", "item_id": item.id]
        case .renameService: ["form": "rename_service"]
        case .newService: ["form": "new_service"]
        case .saveLook: ["form": "save_look_preset"]
        case .renameLook(let look): ["form": "rename_look_preset", "preset_id": look.id]
        case .addSlide(let item): ["form": "add_slide", "item_id": item.id]
        case .editSlide(let slide): ["form": "edit_slide", "slide_id": slide.id]
        }
    }

    var id: String {
        switch self {
        case .addItem: return "add-item"
        case .editItem(let item): return "edit-" + item.id
        case .renameService: return "service-title"
        case .newService: return "new-service"
        case .addSlide(let item): return "new-slide-" + item.id
        case .editSlide(let slide): return "slide-" + slide.id
        case .saveLook: return "save-look"
        case .renameLook(let look): return "rename-look-" + look.id
        }
    }
}

typealias ShowDeskSheet = (DeskSheet) -> Void

struct DeskEmpty: View {
    let icon: String
    let title: String
    var action: String? = nil
    var tapped: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(Desk.font(size: 26, weight: .light)).foregroundStyle(Desk.secondary)
                .frame(width: 68, height: 68)
                .background(.white.opacity(0.05), in: Circle())
                .overlay { Circle().strokeBorder(Desk.edge.opacity(0.7), lineWidth: 1) }
            Text(title).font(Desk.font(size: 15, weight: .semibold)).foregroundStyle(Desk.secondary)
                .multilineTextAlignment(.center)
            if let action, let tapped {
                Button(action, action: tapped).buttonStyle(DeskControl(primary: true))
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


/// A group of related settings. In the Settings window it takes the System Settings look: a soft grouped box with a
/// hairline edge.
private struct DeskCard: ViewModifier {
    let padding: CGFloat
    let highlight: Color?
    @Environment(\.inSettingsWindow) private var inSettings

    func body(content: Content) -> some View {
        if inSettings, highlight == nil {
            content.padding(.horizontal, 14).padding(.vertical, 10)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 1).allowsHitTesting(false) }
        } else {
            content.padding(padding)
                .background((highlight ?? .white).opacity(highlight == nil ? 0.045 : 0.10), in: Desk.cardShape)
                .overlay {
                    Desk.cardShape.strokeBorder(highlight?.opacity(0.55) ?? Desk.edge.opacity(0.75), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    /// A checkbox on the Mac. iPadOS has no checkbox, so there it is a button that stays lit while on.
    func checkboxToggle() -> some View {
        #if os(macOS)
        toggleStyle(.checkbox)
        #else
        toggleStyle(.button)
        #endif
    }
}

extension View {
    /// A button drawn as a link: the Mac's link style, and on iPad a plain tinted button.
    func linkButton() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }
}

extension View {
    /// The Mac's borderless pull-down menu: its label in the tint color with a small arrow after it. macOS draws this
    /// itself; iPadOS draws a plain button, so on iPad and iPhone Screens draws the Mac's look.
    func macMenuStyle() -> some View {
        #if os(macOS)
        menuStyle(.borderlessButton)
        #else
        menuStyle(MacPullDownMenuStyle())
        #endif
    }
}

#if os(iOS)
/// What macOS draws for a borderless pull-down's label: its picture, then its words, in the accent color at the
/// standard size, whatever font, color or background the label asks for. iPad menus that the Mac draws this way use it.
struct MacMenuTitle: View {
    let title: String?
    let systemImage: String?

    init(_ title: String?, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            if let title { Text(title).lineLimit(1) }
        }
    }
}

/// The Mac's borderless pull-down menu, drawn on iPad: the label in the tint color, then a small down arrow unless
/// the menu hides its indicator, as macOS does.
struct MacPullDownMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View { PullDown(configuration: configuration) }

    private struct PullDown: View {
        let configuration: MenuStyleConfiguration
        @Environment(\.menuIndicatorVisibility) private var indicator

        var body: some View {
            HStack(spacing: 4) {
                // macOS draws a pull-down's name at its standard 13 points unless the label sets its own size.
                Menu(configuration).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).foregroundStyle(.tint)
                    .font(.system(size: 13))
                if indicator != .hidden {
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tint).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
    }
}
#endif

extension View {
    /// The Mac's pop-up menu for a Picker: its choice in the text color at the size around it, with the up and down
    /// arrows. macOS draws this itself; iPadOS draws the choice large in the tint color, so there Screens sets it to
    /// the Mac's color and size.
    func macPopUpPicker() -> some View {
        #if os(macOS)
        pickerStyle(.menu)
        #else
        pickerStyle(.menu).tint(Desk.primary).controlSize(.small)
        #endif
    }
}
