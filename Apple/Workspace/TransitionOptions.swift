import SwiftUI

struct TransitionOptions: View {
    let store: StudioStore
    let channel: TransitionChannel
    let value: TransitionSpec?
    let onChange: ((TransitionSpec) throws -> Void)?
    let offersPreview: Bool
    @ObservedObject private var workspace = TransitionWorkspace.shared
    init(store: StudioStore, channel: TransitionChannel,
         value: TransitionSpec? = nil, offersPreview: Bool = true, onChange: ((TransitionSpec) throws -> Void)? = nil) {
        self.store = store
        self.channel = channel
        self.value = value
        self.offersPreview = offersPreview
        self.onChange = onChange
    }
    @ObservedObject private var settings = TransitionSettings.shared
    @FocusState private var editingDuration: Bool
    private var spec: TransitionSpec { value ?? settings.spec(for: channel) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                shortcut(.cut)
                shortcut(.dissolve)
                Spacer()
                Button {
                    workspace.apply("set_transition_browser", ["panel": workspace.panel == .gallery ? "settings" : "gallery"], to: store)
                } label: {
                    Label("Effects", systemImage: "square.grid.2x2").font(Desk.font(size: 12, weight: .semibold))
                }.buttonStyle(DeskControl()).accessibilityLabel(channel.title + " effect gallery")
            }
            HStack {
                Label(spec.kind.title, systemImage: spec.kind.symbol).font(Desk.font(size: 13, weight: .semibold))
                Spacer()
                if offersPreview {
                    Button { workspace.apply("set_transition_browser", ["panel": workspace.panel == .preview ? "gallery" : "preview"], to: store) } label: {
                        Image(systemName: "play.rectangle")
                    }.buttonStyle(DeskIconButton(size: 26, active: workspace.panel == .preview)).accessibilityLabel("Preview " + channel.rawValue + " transition")
                        .accessibilityAddTraits(workspace.panel == .preview ? .isSelected : [])
                        .help("Play or scrub the transition")
                }
                let favorite = settings.favorite(for: spec)
                if favorite != nil {
                    Button { editName(spec) } label: {
                        Image(systemName: "pencil")
                    }.buttonStyle(DeskIconButton(size: 26)).accessibilityLabel("Rename transition favorite")
                        .help(favorite?.name ?? "Name this favorite")
                }
                Button {
                    do {
                        var args = spec.favoriteKey.record
                        args["favorite"] = favorite == nil
                        try store.perform("set_transition_favorite", args)
                        workspace.issue = nil
                    } catch { workspace.issue = error.localizedDescription }
                } label: {
                    Image(systemName: favorite == nil ? "star" : "star.fill")
                }.buttonStyle(DeskIconButton(size: 26, tint: favorite == nil ? nil : channel.tint)).accessibilityLabel(favorite == nil ? "Save transition favorite" : "Remove transition favorite")
            }
            Divider()
            if spec.kind.supportsDirection {
                TransitionDirectionPicker(spec: spec) { direction in
                    var updated = spec
                    updated.direction = direction
                    apply(updated)
                }
            }
            HStack {
                Text("Duration").font(Desk.font(size: 12.5, weight: .medium))
                Spacer()
                if spec.kind == .cut { Text("Instant").foregroundStyle(.secondary) }
                else {
                    TextField("Seconds", text: Binding(get: { workspace.durationText ?? spec.duration.formatted(.number.precision(.fractionLength(0...3))) }, set: { workspace.apply("edit_transition_duration_field", ["action": "edit", "text": $0], to: store) }))
                        .multilineTextAlignment(.trailing).monospacedDigit().textFieldStyle(.roundedBorder)
                        .frame(width: 60).focused($editingDuration)
                        .accessibilityLabel(channel.title + " duration in seconds")
                        .onSubmit { commitDuration() }
                        .onChange(of: editingDuration) { _, focused in if !focused { commitDuration() } }
                    Text("s").foregroundStyle(.secondary)
                }
            }
            if spec.kind != .cut {
                Slider(value: Binding(get: { max(0.1, spec.duration) }, set: { setDuration(($0 * 10).rounded() / 10) }), in: 0.1...5, step: 0.1)
                    .accessibilityLabel(channel.title + " transition duration")
                    .accessibilityValue(spec.duration.formatted() + " seconds")
                HStack {
                    Text("0.1 s")
                    Spacer()
                    Text("5 s")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if offersPreview && workspace.panel == .preview {
                Divider()
                TransitionPreview(store: store, channel: channel, spec: spec)
            } else if workspace.panel == .gallery || (!offersPreview && workspace.panel == .preview) {
                Divider()
                TransitionGallery(store: store, channel: channel, spec: spec, apply: apply, rename: editName)
            }
            if let problem = workspace.issue { Text(problem).font(.caption).foregroundStyle(Desk.live) }
        }
        .onChange(of: spec) { _, _ in workspace.clearDurationDraft() }
        .alert("Name transition favorite", isPresented: Binding(get: { workspace.namingPreset != nil }, set: { _ in }),
               presenting: workspace.namingPreset) { _ in
            TextField("Favorite name", text: Binding(get: { workspace.favoriteName }, set: { workspace.apply("edit_transition_favorite_name", ["action": "edit", "name": $0], to: store) }))
            Button("Cancel", role: .cancel) { workspace.apply("edit_transition_favorite_name", ["action": "cancel"], to: store) }
            Button("Save") { workspace.apply("edit_transition_favorite_name", ["action": "save"], to: store) }
        } message: { preset in Text(preset.summary) }
    }

    private func editName(_ preset: TransitionSpec) {
        var fields = preset.record
        fields["action"] = "open"
        workspace.apply("edit_transition_favorite_name", fields, to: store)
    }

    private func shortcut(_ kind: CueTransition) -> some View {
        Button { apply(TransitionSpec(kind: kind, duration: spec.duration == 0 ? 0.35 : spec.duration)) } label: {
            Label(kind.title, systemImage: kind.symbol)
                .font(Desk.font(size: 12, weight: .semibold)).padding(.horizontal, 11).frame(height: 28)
                .foregroundStyle(kind == spec.kind ? channel.tint : Desk.secondary)
                .background(kind == spec.kind ? channel.tint.opacity(0.18) : .white.opacity(0.06), in: Capsule())
                .overlay { Capsule().strokeBorder(kind == spec.kind ? channel.tint.opacity(0.45) : Desk.edge.opacity(0.6), lineWidth: 1) }
                .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(kind == spec.kind ? .isSelected : [])
            .accessibilityIdentifier("transition-shortcut-" + kind.rawValue)
    }

    private func commitDuration() {
        guard workspace.durationText != nil else { return }
        do { try store.perform("edit_transition_duration_field", ["action": "commit"]); workspace.issue = nil }
        catch { workspace.issue = error.localizedDescription }
    }
    private func setDuration(_ seconds: Double) {
        var updated = spec
        updated.duration = seconds
        apply(updated)
    }

    private func apply(_ choice: TransitionSpec) {
        do {
            if let onChange {
                try onChange(choice.kind == .cut ? choice.favoriteKey : choice)
            } else {
                var fields = choice.record
                fields["channel"] = channel.rawValue
                try store.perform("set_transition", fields)
            }
            workspace.issue = nil
        } catch { workspace.issue = error.localizedDescription }
    }
}
