#if os(iOS)
import SwiftUI

/// The small device remote: the operator's window on iPhone, for running a service with one hand. One display is across
/// the top, the tab is under it, and Clear floats under the thumb. Turned sideways, the display and Clear are on the left. The display can be hidden in
/// Settings › Remote Control, which gives the tab the whole screen either way. Pages without a tab, such as Looks, open in place of the tabs.
struct PhoneWorkspace<Page: View>: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ViewBuilder let page: () -> Page
    @ObservedObject private var layout = PhoneLayout.shared
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var workspace = ShowWorkspace.shared
    /// While the keyboard is up, the live view and the buttons below make room for what is being typed.
    @State private var keyboardUp = false

    var body: some View {
        GeometryReader { area in
            if let tab = layout.tab {
                let wide = area.size.width > area.size.height
                // Only the display needs a column of its own sideways.
                let beside = wide && layout.showsDisplay
                let side = min(340, area.size.width * 0.4)
                let arrangement = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                arrangement {
                    VStack(spacing: 10) {
                        PhoneHeader(store: store, showsDisplays: !layout.showsDisplay, run: run)
                        PremiumMessage(run: run)
                        if layout.showsDisplay, wide || !keyboardUp {
                            PhoneMonitor(store: store, wide: wide, run: run)
                        }
                        if beside {
                            Spacer(minLength: 0)
                            PhoneClearButton(store: store, run: run).frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 8)
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, wide ? 10 : 4).padding(.bottom, beside ? 0 : 6)
                    .frame(width: beside ? side : nil)
                    tabs(tab, wide: wide, beside: beside, window: CGSize(width: area.size.width + area.safeAreaInsets.leading + area.safeAreaInsets.trailing,
                                                         height: area.size.height + area.safeAreaInsets.top + area.safeAreaInsets.bottom))
                }
                .overlay { PhoneClearLayers(store: store, open: layout.sheet == .clear, wide: wide, beside: beside, run: run) }
            } else if [.edit, .themes].contains(navigation.destination), navigation.form == nil {
                DeskEmpty(icon: "pencil", title: "Slides and themes are designed on a Mac or iPad.", action: "Back to slides") {
                    run("open_phone_tab", ["tab": "slides"])
                }
            } else {
                page().environment(\.deskClose, { run("open_phone_tab", ["tab": "slides"]) })
            }
        }
        .sheet(item: Binding(get: { layout.sheet == .clear ? nil : layout.sheet }, set: { if $0 == nil { run("show_phone_sheet", ["sheet": "none"]) } })) { sheet in
            PhoneSheet(store: store, sheet: sheet, run: run)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }

    private func tabs(_ tab: PhoneLayout.Tab, wide: Bool, beside: Bool, window: CGSize) -> some View {
        TabView(selection: Binding(get: { tab }, set: { run("open_phone_tab", ["tab": $0.rawValue]) })) {
            ForEach(PhoneLayout.Tab.allCases) { choice in
                Group {
                    switch choice {
                    case .slides: PhoneSlides(store: store, run: run, wide: wide)
                    case .bible: PhoneBible(store: store, wide: wide)
                    case .media: MediaBrowser(store: store, horizontal: false, close: {})
                    case .controls: PhoneControls(store: store, run: run)
                    case .live: BroadcastDesk(store: store).environment(\.hidesDeskHeading, true)
                    }
                }
                .overlay(alignment: .bottom) { if choice == tab { DirectorCardView(run: run).padding(.bottom, 64) } }
                // Sideways, a page starts at the very top of the screen. The slides' headings reach the edge on purpose.
                .safeAreaPadding(.top, beside && choice != .slides ? 10 : 0)
                .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                    if !beside, !keyboardUp { PhoneClearButton(store: store, run: run).padding(.horizontal, 16).padding(.vertical, 8) }
                }
                // A tab view covers the window's backdrop, so it draws the same one, lined up with what shows above it.
                .background(alignment: .bottomTrailing) {
                    Color.clear.overlay(alignment: .bottomTrailing) { DeskBackdrop().frame(width: window.width, height: window.height) }.clipped().ignoresSafeArea()
                }
                .tabItem { Label(choice.title, systemImage: choice.symbol) }
                .tag(choice)
            }
        }
    }
}

// MARK: Top

/// The service being run, which opens the service page, then the audience screens and Settings.
private struct PhoneHeader: View {
    @ObservedObject var store: StudioStore
    /// While the display is hidden, its menu is too, so the displays open from here.
    let showsDisplays: Bool
    let run: DeskRun
    @ObservedObject private var workspaces = Workspaces.shared
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { run("show_phone_sheet", ["sheet": "service"]) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(store.service.title).font(Desk.font(size: 20, weight: .bold)).tracking(-0.4).lineLimit(1)
                        Image(systemName: "chevron.down").font(Desk.font(size: 11, weight: .bold)).foregroundStyle(Desk.secondary)
                    }
                    HStack(spacing: 5) {
                        if account.showsSignedOutWarning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Desk.warning) }
                        Text(place).lineLimit(1)
                    }
                    .font(Desk.font(size: 12.5, weight: .medium)).foregroundStyle(other.isRunning ? Desk.accent : Desk.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Service: \(store.service.title)").accessibilityHint("Opens the service order and other services")
            .accessibilityIdentifier("phone-service")
            Spacer(minLength: 4)
            if showsDisplays {
                Button { run("show_phone_sheet", ["sheet": "displays"]) } label: { PhoneRoundIcon(symbol: "display") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Displays").accessibilityIdentifier("phone-displays")
            }
            // Screens are opened at the computer they are connected to.
            if other.mac == nil {
                let on = !AudienceSwitch.shared.showing(store, router).isEmpty
                Button { run("set_audience_screens", ["on": !on]) } label: { PhoneRoundIcon(symbol: "power", tint: on ? Desk.next : Desk.live) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Audience screens").accessibilityValue(on ? "On" : "Off").accessibilityIdentifier("audience-screens")
            }
            Button { run("show_ask_ai", ["visible": true]) } label: { PhoneRoundIcon(symbol: "sparkles") }
                .buttonStyle(.plain)
                .accessibilityLabel("Ask AI").accessibilityIdentifier("phone-ask-ai")
            Button { run("open_settings", [:]) } label: { PhoneRoundIcon(symbol: "gearshape.fill") }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings").accessibilityIdentifier("phone-settings")
        }
        .frame(minHeight: 46)
    }

    private var place: String {
        if let mac = other.mac { return (other.isRunning ? "Running " : "Preparing ") + mac.name }
        return workspaces.open.id == Workspace.thisMacID ? "This iPhone" : workspaces.open.name
    }
}

/// A round glass button big enough for a thumb.
struct PhoneRoundIcon: View {
    let symbol: String
    var tint: Color = Desk.primary
    var size: CGFloat = 42

    var body: some View {
        Image(systemName: symbol).font(Desk.font(size: size * 0.4, weight: .semibold)).foregroundStyle(tint)
            .frame(width: size, height: size).contentShape(Circle())
            .deskGlass(in: Circle(), interactive: true)
    }
}

/// One display exactly as its screen draws it, across the whole width as a video player shows it, with a button under it
/// that chooses which display that is.
private struct PhoneMonitor: View {
    @ObservedObject var store: StudioStore
    let wide: Bool
    let run: DeskRun
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        VStack(spacing: 6) {
            if wide { picture.deskPreviewFrame(ring: nil, radius: 12) } else { picture.padding(.horizontal, -16) }
            chooser
        }
    }

    private var picture: some View {
        let output = store.selectedOutput
        return Color.black.aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let output { OutputSurface(output: output) }
                if output?.hasContent != true, output?.channels?.clearingMedia == nil {
                    Image(systemName: "display").font(Desk.font(size: 30, weight: .light)).foregroundStyle(Desk.quiet.opacity(0.7))
                }
            }
            .overlay { DisplayMeterOverlay() }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(output?.name ?? "No display"): \(output?.contentSummary ?? "")").accessibilityIdentifier("phone-live-view")
    }

    private var chooser: some View {
        let output = store.selectedOutput
        let status = output.map { OutputCardStatus(output: $0, route: other.route($0.id), broadcastOutputID: other.onAirOutputID) }
        let onAir = status == .live
        return HStack(spacing: 8) {
            Menu {
                Section("Display to show here") {
                    ForEach(store.outputs) { choice in
                        MenuCheckChoice(title: choice.name, checked: choice.id == output?.id) { run("select_output", ["output_id": choice.id]) }
                    }
                }
                Button { run("show_phone_sheet", ["sheet": "displays"]) } label: { Label("All displays and Send to…", systemImage: "rectangle.on.rectangle") }
                if other.mac == nil { DisplayMetersMenu(run: run) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "display").foregroundStyle(Desk.secondary)
                    Text(output?.name ?? "No display").lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 10, weight: .bold)).foregroundStyle(Desk.secondary)
                }
                .font(Desk.font(size: 15, weight: .semibold)).foregroundStyle(Desk.primary)
                .frame(minHeight: 38).contentShape(Rectangle())
            }
            .accessibilityLabel("Display: \(output?.name ?? "none")").accessibilityHint("Chooses the display shown here").accessibilityIdentifier("phone-display")
            Spacer(minLength: 6)
            if let status {
                DeskPill(text: status.rawValue, color: onAir ? Desk.live : status == .clear ? Desk.quiet : Desk.accent, filled: onAir, label: Desk.label(on: .live))
            }
        }
    }
}

// MARK: Bottom

/// The Clear button, floating over every tab, with how many layers of the display are showing.
private struct PhoneClearButton: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun

    var body: some View {
        let showing = LiveChannel.allCases.filter { store.selectedOutput?.isActive($0) == true }.count
        Button { run("show_phone_sheet", ["sheet": "clear"]) } label: {
            PhoneRoundIcon(symbol: "eraser.fill", tint: showing > 0 ? Desk.live : Desk.primary, size: 54)
                .overlay(alignment: .topTrailing) {
                    if showing > 0 {
                        Text("\(showing)").font(Desk.font(size: 12, weight: .bold)).foregroundStyle(Desk.label(on: .live))
                            .frame(minWidth: 21, minHeight: 21).background(Desk.live, in: Circle()).offset(x: 3, y: -3)
                    }
                }
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel("Clear layers").accessibilityValue(showing == 1 ? "1 layer showing" : "\(showing) layers showing").accessibilityIdentifier("phone-clear")
    }
}

/// The pop-up over the Clear button: the display to clear, each of its layers, and Clear All. It stays open while layers
/// are cleared, until a tap anywhere outside it.
private struct PhoneClearLayers: View {
    @ObservedObject var store: StudioStore
    let open: Bool
    let wide: Bool
    /// The Clear button is in the left column rather than at the bottom right.
    let beside: Bool
    let run: DeskRun
    @Environment(\.operatorMotionEnabled) private var motionEnabled

    var body: some View {
        ZStack(alignment: beside ? .bottomLeading : .bottomTrailing) {
            if open {
                // The tap comes before the safe area, so the screen's edges close it too.
                Color.black.opacity(0.4).onTapGesture { close() }
                    .accessibilityLabel("Close").accessibilityAddTraits(.isButton)
                    .ignoresSafeArea()
                panel
                    // It sits above the button that opened it.
                    .padding(.horizontal, 16).padding(.bottom, wide ? 70 : 126)
                    .transition(.scale(scale: 0.92, anchor: beside ? .bottomLeading : .bottomTrailing).combined(with: .opacity))
                    .accessibilityAddTraits(.isModal).accessibilityAction(.escape) { close() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(motionEnabled ? .easeOut(duration: 0.18) : nil, value: open)
    }

    private func close() { run("show_phone_sheet", ["sheet": "none"]) }

    private var panel: some View {
        let output = store.selectedOutput
        return VStack(alignment: .leading, spacing: 12) {
            if store.outputs.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) { ForEach(store.outputs) { display($0, chosen: $0.id == output?.id) } }
                }
                .scrollIndicators(.hidden)
            } else {
                Text(output?.name ?? "No display").font(Desk.font(size: 15, weight: .semibold)).foregroundStyle(Desk.primary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: wide ? 4 : 2), spacing: 8) {
                ForEach(LiveChannel.allCases) { layer($0, on: output) }
            }
            // Media fading out can still be cleared for a moment, so this looks again every second.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let active = output?.canClearAll(at: context.date) == true
                Button { if let id = output?.id { run("clear_output", ["output_id": id]) } } label: {
                    Text("Clear All").font(Desk.font(size: 17, weight: .bold))
                        .foregroundStyle(active ? Desk.label(on: .live) : Desk.quiet)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(active ? Desk.live : Color.white.opacity(0.07), in: Desk.rounded(14))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePressStyle()).disabled(!active).accessibilityIdentifier("phone-clear-all")
            }
        }
        .padding(14)
        .frame(maxWidth: wide ? 620 : 400)
        .deskGlass(in: Desk.rounded(24))
    }

    private func display(_ output: StudioOutput, chosen: Bool) -> some View {
        Button { run("select_output", ["output_id": output.id]) } label: {
            HStack(spacing: 6) {
                Text(output.name).lineLimit(1)
                if output.hasContent { Circle().fill(Desk.live).frame(width: 7, height: 7) }
            }
            .font(Desk.font(size: 14, weight: .semibold)).foregroundStyle(chosen ? Desk.primary : Desk.secondary)
            .padding(.horizontal, 14).frame(minHeight: 38)
            .background(.white.opacity(chosen ? 0.18 : 0.06), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func layer(_ channel: LiveChannel, on output: StudioOutput?) -> some View {
        let active = output?.isActive(channel) == true
        return Button { if let id = output?.id { run("clear_output_channel", ["output_id": id, "channel": channel.rawValue]) } } label: {
            HStack(spacing: 8) {
                Image(systemName: channel.symbol).font(Desk.font(size: 14, weight: .semibold))
                Text(channel.title).font(Desk.font(size: 14.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(active ? Desk.label(on: .live) : Desk.quiet)
            .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 50)
            .background(active ? Desk.live : Color.white.opacity(0.07), in: Desk.rounded(14))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle()).disabled(!active)
        .accessibilityLabel("Clear " + channel.title).accessibilityValue(active ? "Showing" : "Clear")
        .accessibilityIdentifier("clear-layer-" + channel.rawValue)
    }
}

/// Large buttons shrink a little while pressed, so a thumb covering one still feels it.
struct PhonePressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? 1 : 0.45).scaleEffect(configuration.isPressed ? 0.96 : 1).brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
#endif
