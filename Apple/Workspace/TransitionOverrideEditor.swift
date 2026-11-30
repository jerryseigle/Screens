import SwiftUI

enum TransitionEditTarget: Hashable, Identifiable {
    case presentation(String)
    case slide(String, String)
    case asset(String)

    var id: Self { self }

    var commandFields: JSONRecord {
        switch self {
        case .presentation(let id): ["scope": "presentation", "target_id": id]
        case .slide(_, let id): ["scope": "slide", "target_id": id]
        case .asset(let id): ["scope": "asset", "target_id": id]
        }
    }
}

extension View {
    func transitionEditor(store: StudioStore) -> some View { modifier(TransitionPopover(store: store)) }
}

private struct TransitionPopover: ViewModifier {
    let store: StudioStore
    @ObservedObject private var workspace = TransitionWorkspace.shared

    func body(content: Content) -> some View {
        content.popover(item: Binding(get: { workspace.target }, set: { value in
            if value == nil, workspace.target != nil { workspace.apply("close_transition_controls", [:], to: store) }
        })) { target in
            TransitionOverrideEditor(store: store, target: target) { workspace.apply("close_transition_controls", [:], to: store) }
        }
    }
}

private struct TransitionOverrideEditor: View {
    @ObservedObject var store: StudioStore
    let target: TransitionEditTarget
    let done: () -> Void
    @ObservedObject private var settings = TransitionSettings.shared
    @ObservedObject private var workspace = TransitionWorkspace.shared
    @State private var problem: String?

    private var item: ServiceItem? {
        switch target {
        case .presentation(let id), .slide(let id, _): store.service.items.first { $0.id == id }
        case .asset: nil
        }
    }
    private var slide: StudioSlide? {
        guard case .slide(_, let id) = target else { return nil }
        return item?.slides.first { $0.id == id }
    }
    private var asset: MediaAsset? {
        if case .asset(let id) = target { return store.service.media.first { $0.id == id } }
        return slide.flatMap { store.media(for: $0) }
    }
    private var channels: [TransitionChannel] {
        switch target {
        case .asset: [.media]
        case .presentation: [.slide, .media]
        case .slide: slide?.hasAssignedMedia == true ? [.slide, .media] : [.slide]
        }
    }
    private var channel: TransitionChannel { channels.contains(workspace.channel) ? workspace.channel : channels[0] }
    private var current: TransitionSpec? {
        switch target {
        case .presentation: item?.transitionOverrides?[channel]
        case .slide: slide?.transitionOverrides?[channel]
        case .asset: asset?.transition
        }
    }
    private var inherited: TransitionSpec {
        if let slide, let item, let spec = slide.inheritedTransition(for: channel, in: item, asset: asset) { return spec }
        return settings.spec(for: channel)
    }
    private var defaultSource: String {
        if case .slide = target {
            if channel == .media, asset?.transition != nil { return "Media file default" }
            if item?.transitionOverrides?[channel] != nil { return "Presentation default" }
        }
        return "Workspace default"
    }
    private var heading: String {
        switch target {
        case .presentation: "Presentation transitions"
        case .slide: "Slide transitions"
        case .asset: "Media transition"
        }
    }
    private var targetName: String? {
        switch target {
        case .presentation: item?.title
        case .slide: slide?.label
        case .asset: asset?.name
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(heading).font(.headline)
                    if let targetName { Text(targetName).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Button(action: done) { Image(systemName: "xmark") }
                    .buttonStyle(DeskIconButton(size: 24)).accessibilityLabel("Close transition settings")
                    .accessibilityIdentifier("close-transition-override")
            }
            if targetName != nil {
                if channels.count > 1 {
                    HStack {
                        ForEach(channels) { choice in
                            Button { workspace.apply("set_transition_browser", ["channel": choice.rawValue], to: store) } label: { Label(choice.title, systemImage: choice.symbol) }
                                .buttonStyle(DeskControl(primary: channel == choice))
                                .accessibilityAddTraits(channel == choice ? .isSelected : [])
                                .accessibilityIdentifier("override-channel-" + choice.rawValue)
                        }
                    }
                }
                Divider()
                HStack {
                    Button("Use default") { update(nil) }
                        .buttonStyle(DeskControl(primary: current == nil))
                        .accessibilityAddTraits(current == nil ? .isSelected : [])
                        .accessibilityIdentifier("transition-use-default")
                    Button("Customize") { if current == nil { update(inherited) } }
                        .buttonStyle(DeskControl(primary: current != nil))
                        .accessibilityAddTraits(current != nil ? .isSelected : [])
                        .accessibilityIdentifier("transition-customize")
                }
                Text((current == nil ? defaultSource : "Custom") + " · " + (current ?? inherited).summary)
                    .font(.callout).foregroundStyle(.secondary)
                    .accessibilityIdentifier("transition-override-summary")
                if current == nil {
                    Button {
                        workspace.apply("set_transition_browser", ["panel": workspace.panel == .preview ? "settings" : "preview"], to: store)
                    } label: { Label("Preview inherited transition", systemImage: "play.rectangle") }
                    .buttonStyle(DeskControl())
                    if workspace.panel == .preview { TransitionPreview(store: store, channel: channel, spec: inherited) }
                }
                if let current {
                    TransitionOptions(store: store, channel: channel, value: current) { try save($0) }
                        .id(channel)
                }
                if let problem { Text(problem).font(.caption).foregroundStyle(Desk.live) }
            } else {
                Text("This item is no longer in the service.").font(.callout)
            }
        }.padding(16).frame(width: 316)
        .presentationCompactAdaptation(.sheet)
    }

    private func save(_ value: TransitionSpec?) throws {
        var fields = target.commandFields
        fields["channel"] = channel.rawValue
        if let value {
            fields.merge(value.record) { _, new in new }
        } else {
            fields["inherit"] = true
        }
        try store.perform("set_transition_override", fields)
    }
    private func update(_ value: TransitionSpec?) {
        do { try save(value); problem = nil }
        catch { problem = error.localizedDescription }
    }
}
