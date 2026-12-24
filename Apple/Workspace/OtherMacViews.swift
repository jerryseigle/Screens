import SwiftUI

// What the operator's window shows comes from the Mac being run. These read this Mac's own players while it is this one.
extension OtherMac {
    /// Another Mac is being run from here and has said what is live.
    var isRunning: Bool { report != nil }
    var music: MusicStatus { report?.music ?? MusicPlayer.shared.status }
    var timeline: TimelineStatus { report?.timeline ?? TimelinePlayer.shared.status }
    func musicLevel(in store: StudioStore) -> Double { report?.musicLevel ?? store.showSetup.audio.musicLevel }
    func isRunningMacro(_ id: String) -> Bool {
        report?.macros.contains { $0.macroID == id } ?? ShowAutomation.shared.running.contains { $0.macroID == id }
    }
    var coming: [ShowAutomation.Upcoming] { report?.coming.compactMap(ShowAutomation.Upcoming.init) ?? ShowAutomation.shared.upcoming }
    func inputs(in store: StudioStore) -> (videoInputs: [VideoInput], audioInputs: [AudioInput]) {
        if mac != nil { return (report?.videoInputs ?? [], report?.audioInputs ?? []) }
        return (store.showSetup.inputs.videoInputs, store.showSetup.inputs.audioInputs)
    }
    /// What an open display is open on, or nil while it is closed.
    func route(_ outputID: String) -> String? { mac == nil ? OutputRouter.shared.routes[outputID] : report?.routes[outputID] }
    func routeLabel(_ outputID: String) -> String? {
        if mac != nil { return report?.routeLabels[outputID] }
        guard let route = route(outputID) else { return nil }
        return OutputRouter.shared.destinations.first { $0.contains(route: route) }?.label(for: route)
    }
    var onAirOutputID: String? { mac == nil ? BroadcastCoordinator.shared.onAirOutputID : report?.broadcast.onAirOutputID }
    var broadcastState: BroadcastState { report.map { BroadcastState(rawValue: $0.broadcast.state) ?? .offline } ?? BroadcastCoordinator.shared.state }
    var recording: Bool { report?.broadcast.recording ?? BroadcastCoordinator.shared.recording }
    var streaming: Bool { report?.broadcast.streaming ?? BroadcastCoordinator.shared.streaming }

    /// The video input there that a source in a display or a slide shows.
    func videoInput(showing source: LiveSourceRef) -> VideoInput? {
        report?.videoInputs.first { $0.id == source.inputID } ?? report?.videoInputs.first { $0.source.fillID == source.fillID }
    }
}

// MARK: Display panel

/// Under the Display panel's heading: whose displays it shows, once there is another Mac to choose, and anyone running
/// this one, with Stop. The icon is green for a Mac that is on and red for one that is off.
struct MacStrips: View {
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var visitors = MacVisitors.shared
    @ObservedObject private var known = KnownScreens.shared
    @ObservedObject private var cloudAssistants = CloudAssistants.shared
    let run: DeskRun

    var body: some View {
        let choices = other.choices
        let shown = other.mac != nil || !choices.isEmpty
        VStack(spacing: 6) {
            if !visitors.visitors.isEmpty { visitorStrip }
            if !cloudAssistants.assistants.isEmpty { assistantStrip }
            if shown { chooser(choices) }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, shown || !visitors.visitors.isEmpty || !cloudAssistants.assistants.isEmpty ? 8 : 0)
    }

    private func chooser(_ choices: [RunnableMac]) -> some View {
        HStack(spacing: 0) {
            Menu {
                MenuCheckChoice(title: "This Mac", picture: Self.picture("desktopcomputer", on: true), checked: other.mac == nil) { run("run_other_mac", [:]) }
                Divider()
                ForEach(choices) { mac in
                    let off = other.presence(mac.id) == .off
                    MenuCheckChoice(title: [mac.name, mac.person].filter { !$0.isEmpty }.joined(separator: " — ") + (off ? " · Off" : ""),
                                    picture: Self.picture("macwindow.on.rectangle", on: !off),
                                    checked: mac.id == other.mac?.id) { run("run_other_mac", ["computer_id": mac.id]) }
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: other.mac == nil ? "desktopcomputer" : "macwindow.on.rectangle")
                        .font(Desk.font(size: 14, weight: .medium)).foregroundStyle(isOn ? Desk.next : Desk.live).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                        if let detail { Text(detail).font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(3).multilineTextAlignment(.leading) }
                    }
                    Spacer(minLength: 4)
                    if other.mac != nil, other.connection == .connecting { ProgressView().controlSize(.mini) }
                    Image(systemName: "chevron.up.chevron.down").font(Desk.font(size: 9, weight: .semibold)).foregroundStyle(Desk.quiet)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("Choose whose displays to work with")
            .accessibilityLabel(title).accessibilityValue((isOn ? "On. " : "Off. ") + (detail ?? "")).accessibilityIdentifier("running-mac")
            if let mac = other.mac {
                if other.connection == .off, other.presence(mac.id) == .on {
                    Button("Run It") { run("run_other_mac", ["computer_id": mac.id]) }
                        .buttonStyle(DeskControl(primary: true)).padding(.trailing, 6)
                        .help("Take control of \(mac.name). Your clicks then change what its screens show.")
                } else if other.connection == .lost {
                    Button("Prepare") { run("run_other_mac", ["computer_id": mac.id, "prepare": true]) }
                        .buttonStyle(DeskControl()).padding(.trailing, 6)
                        .help("Stop waiting for \(mac.name) and set up its displays instead")
                }
            }
        }
        .background(other.mac == nil ? AnyShapeStyle(.white.opacity(0.04)) : AnyShapeStyle(Desk.selected), in: Desk.controlShape)
        .overlay { Desk.controlShape.strokeBorder(other.mac == nil ? Desk.edge.opacity(0.6) : Desk.accent.opacity(0.55), lineWidth: 1).allowsHitTesting(false) }
    }

    /// Mac menus draw symbols in the menu's text color, so these are pictures.
    private static func picture(_ symbol: String, on: Bool) -> Image { MenuPicture.symbol(symbol, color: on ? Desk.next : Desk.live) }

    private var isOn: Bool {
        guard let mac = other.mac else { return true }
        return other.connection != .lost && other.presence(mac.id) != .off
    }

    private var title: String {
        guard let mac = other.mac else { return "Running This Mac" }
        switch other.connection {
        case .connecting: return "Connecting to " + mac.name
        case .running: return "Running " + mac.name
        case .lost: return "Lost " + mac.name
        case .off: return "Preparing " + mac.name
        }
    }

    private var detail: String? {
        guard let mac = other.mac else { return nil }
        switch other.connection {
        case .connecting: return nil
        case .running: return other.others.isEmpty ? nil : "Also running it: " + other.others.joined(separator: ", ")
        case .lost: return "Its screens stay as they were."
        case .off:
            switch other.presence(mac.id) {
            case .on: return "It's on."
            case .closed: return "It's on, but others can't run it. Turn that on there in Settings › Remote Control."
            case .off: return "It's off. Slides show only here, and setup is saved for when it's on."
            }
        }
    }

    private var visitorStrip: some View {
        HStack(spacing: 9) {
            Image(systemName: "person.crop.circle").font(Desk.font(size: 14, weight: .medium)).foregroundStyle(Desk.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(visitorTitle).font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(2)
                if visitors.visitors.contains(where: \.watching) { Text("Watching live video").font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary) }
            }
            Spacer(minLength: 4)
            Button("Stop") { run("set_remote_control", ["enabled": false]) }
                .buttonStyle(DeskControl())
                .help("Stop others running this Mac. What is live stays up. Turn it back on in Settings › Remote Control.")
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .background(Desk.selected, in: Desk.controlShape)
        .accessibilityElement(children: .contain).accessibilityIdentifier("mac-visitors")
    }

    /// A chatbot running this computer from the cloud, with Stop.
    private var assistantStrip: some View {
        HStack(spacing: 9) {
            Image(systemName: "sparkles").font(Desk.font(size: 14, weight: .medium)).foregroundStyle(Desk.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(assistantTitle).font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(2)
                Text("For " + Array(Set(cloudAssistants.assistants.map(\.person))).sorted().formatted(.list(type: .and)))
                    .font(Desk.font(size: 10.5)).foregroundStyle(Desk.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button("Stop") { run("set_cloud_assistant_control", ["enabled": false]) }
                .buttonStyle(DeskControl())
                .help("Stop AI running Screens here from the cloud. What is live stays up. Turn it back on in Settings › AI.")
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .background(Desk.selected, in: Desk.controlShape)
        .accessibilityElement(children: .contain).accessibilityIdentifier("cloud-assistants")
    }

    private var assistantTitle: String {
        let names = cloudAssistants.assistants.map(\.name)
        return names.formatted(.list(type: .and)) + (names.count == 1 ? " is running Screens here" : " are running Screens here")
    }

    private var visitorTitle: String {
        let names = visitors.visitors.map { $0.person.isEmpty ? $0.computer : $0.person }
        return names.formatted(.list(type: .and)) + (names.count == 1 ? " is running this Mac" : " are running this Mac")
    }
}

// MARK: Pictures

/// A video input of the Mac being run: its live picture, or its name until there is one. It never opens a camera here.
struct OtherMacPicture: View {
    let input: VideoInput?
    let name: String
    var scaling = MediaScaling.fill
    var mirrored = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / LiveVideoGrid.picturesPerSecond)) { _ in
            if let input, let frame = OtherMacVideo.shared.frame(for: input.id) {
                MediaPicture(image: Image(decorative: frame, scale: 1), scaling: scaling).scaleEffect(x: mirrored ? -1 : 1, y: 1)
            } else {
                ObjectPlaceholder(symbol: "video.fill", title: input?.name ?? name)
            }
        }
    }
}
