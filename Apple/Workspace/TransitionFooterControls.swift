import SwiftUI

struct TransitionFooterControls: View {
    let store: StudioStore
    @ObservedObject private var workspace = TransitionWorkspace.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            controls(detailed: true, heading: true)
            controls(detailed: false, heading: true)
            controls(detailed: false, heading: false)
        }
        .popover(isPresented: Binding(get: { workspace.footer }, set: { value in
            if !value, workspace.footer { workspace.apply("close_transition_controls", [:], to: store) }
        })) {
            let channel = workspace.channel
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(channel.title + " transition", systemImage: channel.symbol).font(.headline)
                    Spacer()
                    Button { workspace.apply("close_transition_controls", [:], to: store) } label: { Image(systemName: "xmark") }
                        .buttonStyle(DeskIconButton(size: 24)).accessibilityLabel("Close transition settings")
                }
                TransitionOptions(store: store, channel: channel)
            }.padding(16).frame(width: 316).presentationCompactAdaptation(.popover)
        }

    }

    private func controls(detailed: Bool, heading: Bool) -> some View {
        HStack(spacing: detailed ? 10 : 6) {
            Button {
                do { try store.perform("open_workspace_view", ["view": "transitions"]) }
                catch { ServiceFiles.shared.issue = error.localizedDescription }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "circle.lefthalf.filled")
                    if heading { Text("Transitions").fontWeight(.medium) }
                }.padding(.horizontal, 7).frame(height: 26)
            }.buttonStyle(DeskRowButton(radius: 13)).accessibilityLabel("Transitions").help("Open transitions and preview")
            ForEach(TransitionChannel.allCases) { channel in
                LayerTransitionButton(store: store, channel: channel, detailed: detailed, open: { gallery in
                    workspace.apply("open_transition_controls", ["scope": "toolbar", "channel": channel.rawValue, "panel": gallery ? "gallery" : "settings"], to: store)
                }, report: { ServiceFiles.shared.issue = $0 })
            }
        }.font(Desk.font(size: 11)).fixedSize(horizontal: true, vertical: false)
    }
}

private struct LayerTransitionButton: View {
    let store: StudioStore
    let channel: TransitionChannel
    let detailed: Bool
    let open: (Bool) -> Void
    let report: (String) -> Void
    @ObservedObject private var settings = TransitionSettings.shared

    private var spec: TransitionSpec { settings.spec(for: channel) }

    var body: some View {
        HStack(spacing: 3) {
            if detailed {
                Text(channel.title).fontWeight(.semibold).foregroundStyle(channel.tint)
                quickEffect(.cut)
                quickEffect(.dissolve)
            }
            Button { open(true) } label: {
                HStack(spacing: 3) {
                    if detailed { Text(spec.summary).monospacedDigit() }
                    else { Text(channel.title).fontWeight(.semibold).foregroundStyle(channel.tint) }
                    Image(systemName: "chevron.down").font(Desk.font(size: 8, weight: .semibold))
                }.padding(.horizontal, 6).frame(height: 26).contentShape(Rectangle())
            }.buttonStyle(DeskRowButton(radius: 13))
                .accessibilityIdentifier("transition-control-" + channel.rawValue)
                .accessibilityLabel(channel.title + " transition").accessibilityValue(spec.summary)
                .help("Choose the " + channel.rawValue + " effect and timing")
        }
    }

    private func quickEffect(_ kind: CueTransition) -> some View {
        Button {
            do {
                try store.perform("set_transition", ["channel": channel.rawValue, "kind": kind.rawValue,
                                                     "duration": spec.duration > 0 ? spec.duration : 0.35])
                if kind == .dissolve { open(false) }
            } catch {
                report(error.localizedDescription)
            }
        } label: {
            Image(systemName: kind.symbol).frame(width: 24, height: 24)
                .foregroundStyle(spec.kind == kind ? channel.tint : Desk.secondary)
                .background(spec.kind == kind ? channel.tint.opacity(0.20) : Color.clear, in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(channel.title + " " + kind.title)
            .accessibilityAddTraits(spec.kind == kind ? .isSelected : [])
            .help(kind == .cut ? "Cut " + channel.rawValue + " immediately" : "Dissolve " + channel.rawValue + " and set duration")
    }
}
