#if os(iOS)
import SwiftUI

/// The row of icons at the top of the Controls tab: one for each kind of control, with a red dot while something there is
/// on. Choosing one shows it below, one at a time, so the page never holds more than one kind. Those with nothing set up
/// come last and are dimmer.
struct PhoneControlPicker: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var workspace = ShowWorkspace.shared
    @ObservedObject private var layout = PhoneLayout.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var inputAudio = InputAudio.shared
    @ObservedObject private var automation = ShowAutomation.shared
    @ObservedObject private var other = OtherMac.shared

    private typealias Kind = PhoneLayout.ControlSection

    var body: some View {
        let order = layout.controlsOrder.filter(isSetUp) + layout.controlsOrder.filter { !isSetUp($0) }
        ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(order) { kind in
                        let chosen = layout.control == kind, on = isOn(kind)
                        Button { run("open_phone_control", ["control": kind.rawValue]) } label: {
                            tile(kind.title, kind.symbol, chosen: chosen)
                                .opacity(chosen || isSetUp(kind) ? 1 : 0.5)
                                .overlay(alignment: .topTrailing) {
                                    if on { Circle().fill(Desk.live).frame(width: 9, height: 9).padding(8) }
                                }
                        }
                        .buttonStyle(PhonePressStyle()).id(kind)
                        .accessibilityLabel(kind.title).accessibilityValue(on ? "On" : "").accessibilityAddTraits(chosen ? .isSelected : [])
                        .accessibilityIdentifier("controls-tab-" + kind.rawValue)
                    }
                    Button { run("show_phone_sheet", ["sheet": "controls_order"]) } label: { tile("Order", "arrow.up.arrow.down", chosen: false).opacity(0.5) }
                        .buttonStyle(PhonePressStyle()).accessibilityLabel("Change order").accessibilityIdentifier("controls-order")
                }
                .padding(.horizontal, 16)
            }
            .onAppear { row.scrollTo(layout.control, anchor: .center) }
            .onChange(of: layout.control) { _, kind in withAnimation(.easeInOut(duration: 0.2)) { row.scrollTo(kind, anchor: .center) } }
        }
        .padding(.bottom, 14)
    }

    private func tile(_ title: String, _ symbol: String, chosen: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(Desk.font(size: 18, weight: .semibold)).frame(height: 22)
                .foregroundStyle(chosen ? Desk.accent : Desk.primary)
            Text(title).font(Desk.font(size: 11.5, weight: .semibold)).lineLimit(1).foregroundStyle(chosen ? Desk.primary : Desk.secondary)
        }
        .frame(width: 74, height: 60)
        .background(.white.opacity(chosen ? 0.16 : 0.06), in: Desk.rounded(15)).contentShape(Rectangle())
    }

    private func isSetUp(_ kind: Kind) -> Bool {
        let setup = store.showSetup
        switch kind {
        case .macros: return !setup.macros.isEmpty
        case .timers: return !setup.timers.isEmpty
        // A quick message needs nothing set up.
        case .messages: return true
        case .stage: return store.outputs.contains(where: \.isStageScreen)
        case .overlays: return !setup.overlays.isEmpty
        case .music: return !setup.musicPlaylists.isEmpty
        case .video:
            let inputs = other.inputs(in: store)
            return !inputs.videoInputs.isEmpty || !inputs.audioInputs.isEmpty
        case .looks: return !store.lookPresets.isEmpty
        case .director: return store.showSetup.director.enabled
        }
    }

    private func isOn(_ kind: Kind) -> Bool {
        switch kind {
        case .macros: store.showSetup.macros.contains { other.isRunningMacro($0.id) }
        case .timers: store.showSetup.timers.contains { store.showLive.timers[$0.id]?.running == true }
        case .messages: store.outputs.contains { $0.channels?.message != nil }
        case .stage: store.outputs.contains { $0.isStageScreen && $0.channels?.stage != nil }
        case .overlays: store.outputs.contains { $0.channels?.overlays?.isEmpty == false }
        case .music: other.music.playing
        case .video: (other.report?.inputsShowing ?? inputAudio.showing).values.contains { !$0.isEmpty }
        case .looks: false
        case .director: store.showSetup.director.enabled
        }
    }
}

/// The card behind one control, with a red edge while it is on.
struct PhoneOnCard: ViewModifier {
    let on: Bool
    var vertical: CGFloat = 12

    func body(content: Content) -> some View {
        content.padding(.horizontal, 14).padding(.vertical, vertical).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(on ? AnyShapeStyle(Desk.live.opacity(0.16)) : AnyShapeStyle(.white.opacity(0.07)), in: Desk.rounded(16))
            .overlay { Desk.rounded(16).strokeBorder(on ? Desk.live : Desk.edge, lineWidth: on ? 1.5 : 1).allowsHitTesting(false) }
            .contentShape(Rectangle())
    }
}

/// The page over Controls where its icons are dragged into order.
struct PhoneControlsOrder: View {
    let run: DeskRun
    @ObservedObject private var layout = PhoneLayout.shared

    var body: some View {
        List {
            Section {
                ForEach(layout.controlsOrder) { kind in Label(kind.title, systemImage: kind.symbol).foregroundStyle(Desk.primary) }
                    .onMove { from, to in
                        var next = layout.controlsOrder
                        next.move(fromOffsets: from, toOffset: to)
                        run("set_phone_controls_order", ["order": next.map(\.rawValue)])
                    }
            } footer: { Text("Drag one by its handle. Those with nothing set up come last in Controls.") }
            Section {
                Button("Use the usual order") { run("set_phone_controls_order", ["order": [String]()]) }
                    .disabled(layout.controlsOrder == PhoneLayout.ControlSection.allCases)
            }
        }
        .environment(\.editMode, .constant(.active)).scrollContentBackground(.hidden)
    }
}
#endif
