import SwiftUI

/// Director in the Display panel and on iPhone: its switch, the last words it heard, and Hold.
struct DirectorStrip: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var director = Director.shared

    private var on: Bool { store.showSetup.director.enabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button { run("set_director", ["enabled": !on]) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform.and.mic").font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(on ? Desk.accent : Desk.secondary)
                        Text("Director").font(Desk.font(size: 12, weight: .semibold)).foregroundStyle(Desk.primary)
                        Text(status).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 8).frame(height: 26)
                }
                .buttonStyle(DeskRowButton(radius: 7))
                .help(on ? "Director is listening and moving the slides. Click to turn it off." : "Turn on Director to follow the singer and the speaker.")
                .accessibilityLabel("Director").accessibilityValue(on ? "On" : "Off").accessibilityIdentifier("director")
                Spacer(minLength: 0)
                if on {
                    if director.canUndo {
                        Button { run("undo_director", [:]) } label: { Image(systemName: "arrow.uturn.backward") }
                            .buttonStyle(DeskIconButton(size: 26)).deskIcon("Take back Director's last change")
                    }
                    Button(director.holding ? "Let go" : "Hold") { run("hold_director", ["on": !director.holding]) }
                        .buttonStyle(DeskControl(primary: director.holding))
                        .help(director.holding ? "Let Director move the slides again." : "Keep what is up until you let go.")
                } else {
                    Button { run("open_settings", ["page": "sync"]) } label: { Image(systemName: "gearshape") }
                        .buttonStyle(DeskIconButton(size: 26)).deskIcon("Director settings")
                }
            }
            if on, let line = director.problem ?? (director.heard.isEmpty ? nil : director.heard) {
                Text(line).font(Desk.font(size: 11)).foregroundStyle(director.problem == nil ? Desk.secondary : Desk.warning)
                    .lineLimit(director.problem == nil ? 1 : 3).truncationMode(.head).padding(.leading, 8)
                    .accessibilityLabel(director.problem ?? "Heard: " + line)
            }
        }
        .padding(.leading, 7).padding(.trailing, 10).padding(.vertical, 6)
    }

    private var status: String {
        guard on else { return "Off" }
        if director.holding { return "Holding" }
        return director.hears ? "Listening" : director.listening.isEmpty ? "No microphone" : ""
    }
}

/// Says that Premium is on and only a person can put it right: no plan, no hours, a late card or signed out. It is above the
/// slides in the main window and on iPhone, and never on a display. It isn't shown without internet, because nothing is
/// known then and Premium comes back by itself. Screens leaves the switch as it is, so the buttons go to where the
/// person changes it.
struct PremiumMessage: View {
    let run: DeskRun
    @ObservedObject private var premium = DirectorPremium.shared
    @ObservedObject private var account = CloudAccount.shared
    @ObservedObject private var workspace = ShowWorkspace.shared

    var body: some View {
        if let message = premium.message, !workspace.showModeActive {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { words(message).frame(minWidth: 260, idealWidth: 330, maxWidth: .infinity, alignment: .leading); buttons; close }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) { words(message); Spacer(minLength: 0); close }
                    HStack(spacing: 8) { buttons }
                }
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
            .deskPanel()
            .accessibilityElement(children: .contain).accessibilityIdentifier("premium-message")
        }
    }

    private func words(_ message: DirectorPremium.Message) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(Desk.font(size: 14, weight: .semibold)).foregroundStyle(Desk.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.title).font(Desk.font(size: 13, weight: .semibold)).foregroundStyle(Desk.primary)
                Text(message.detail).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("Open Settings") { run("open_settings", ["page": "sync"]) }.buttonStyle(DeskControl())
        if premium.state == .signedOut { Button("Sign In…") { run("sign_in_to_cloud", [:]) }.buttonStyle(DeskControl(primary: true)) }
        else if account.isOwner { Button("Manage Billing…") { run("open_cloud_website", ["page": "billing"]) }.buttonStyle(DeskControl(primary: true)) }
    }

    private var close: some View {
        Button { run("hide_premium_message", [:]) } label: { Image(systemName: "xmark") }.buttonStyle(DeskIconButton(size: 26)).deskIcon("Close this message")
    }
}

/// One suggestion at a time over the bottom of the slides, with its countdown. It never reaches a display.
struct DirectorCardView: View {
    let run: DeskRun
    @ObservedObject private var director = Director.shared
    @Environment(\.operatorMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let card = director.card {
                HStack(spacing: 12) {
                    Image(systemName: "waveform.and.mic").font(Desk.font(size: 15, weight: .semibold)).foregroundStyle(Desk.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.action.title).font(Desk.font(size: 14, weight: .semibold)).foregroundStyle(Desk.primary).lineLimit(1)
                        if !card.reasons.isEmpty { Text(card.reasons.joined(separator: ", ").capitalizedFirst).font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 8)
                    TimelineView(.periodic(from: card.madeAt, by: 0.5)) { now in
                        Text("\(max(0, Int(card.decidesAt.timeIntervalSince(now.date).rounded(.up))))").font(Desk.font(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Desk.secondary)
                    }
                    .frame(width: 20).help("Director decides by itself when this reaches zero.").accessibilityLabel("Seconds left")
                    Button("Not this time") { run("answer_director_card", ["show": false]) }.buttonStyle(DeskControl())
                    Button("Show now") { run("answer_director_card", ["show": true]) }.buttonStyle(DeskControl(primary: true))
                }
                .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 560)
                .deskPanel().padding(.horizontal, 12).padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain).accessibilityLabel("Director suggests " + card.action.title)
            }
        }
        .animation(motionEnabled && !reduceMotion ? .easeInOut(duration: 0.2) : nil, value: director.card?.id)
    }
}

// MARK: Find Scripture

/// Listens for the passage being said or read and opens it. A click listens until it has an answer; holding it down
/// listens until it is let go.
struct FindScriptureButton: View {
    let run: DeskRun
    @ObservedObject private var director = Director.shared
    @State private var pressed: Date?

    private var listening: Bool { director.finding?.listens == true }

    var body: some View {
        Image(systemName: listening ? "waveform" : "mic").font(Desk.font(size: 13, weight: .semibold))
            .symbolEffect(.variableColor.iterative, isActive: listening)
            .frame(width: 14)
            .foregroundStyle(listening ? Desk.onAccent : Desk.accent)
        .padding(.horizontal, 10).frame(height: 30)
        .background(listening ? AnyShapeStyle(Desk.accent) : AnyShapeStyle(.white.opacity(0.07)), in: Capsule())
        .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
        .contentShape(Capsule()).fixedSize()
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
            guard pressed == nil else { return }
            pressed = Date()
            run("find_scripture", ["action": listening ? "stop" : "start"])
        }.onEnded { _ in
            // Held down, it listens only until it is let go.
            if let pressed, Date().timeIntervalSince(pressed) > 0.6, listening { run("find_scripture", ["action": "stop"]) }
            pressed = nil
        })
        .help("Find the passage being said or read, and open it ready to show. Hold it down to listen only while you hold.")
        .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel("Find Scripture").accessibilityValue(listening ? "Listening" : "")
        .accessibilityAction { run("find_scripture", ["action": listening ? "stop" : "start"]) }
        .accessibilityIdentifier("find-scripture")
    }
}

/// What Find Scripture found, or the few it might be.
struct FindScriptureResult: View {
    let run: DeskRun
    @ObservedObject private var director = Director.shared

    var body: some View {
        if let finding = director.finding {
            VStack(alignment: .leading, spacing: 6) {
                if let found = finding.found {
                    Text("Found \(found). Click its slide to show it.").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
                } else if finding.choices.isEmpty {
                    Text(director.problem ?? (director.heard.isEmpty ? "Listening for a reference or a verse being read." : "Hearing: " + director.heard))
                        .font(Desk.font(size: 12)).foregroundStyle(Desk.secondary).lineLimit(2)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(finding.choices) { choice in
                                Button { run("find_scripture", ["action": "choose", "reference": choice.reference]) } label: {
                                    Text(choice.reference).fontWeight(.semibold) + Text("  " + choice.why).foregroundStyle(Desk.secondary)
                                }.buttonStyle(DeskControl())
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
        }
    }
}
