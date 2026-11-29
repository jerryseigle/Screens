import SwiftUI

struct DisplayLooksDesk: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    let done: () -> Void
    @ObservedObject private var navigation = DeskNavigation.shared

    private var focusedOutput: StudioOutput? {
        store.outputs.first { $0.id == navigation.lookOutputID }
    }

    private var displaySelection: Binding<String?> {
        Binding(get: { focusedOutput?.id }, set: { id in
            var arguments: JSONRecord = ["view": "looks"]
            arguments["look_output_id"] = id
            run("open_workspace_view", arguments)
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Looks", symbol: "rectangle.3.group", detail: "Changes take effect on your displays immediately.", done: done)
            DeskRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Picker("Display to configure", selection: displaySelection) {
                            Text("All displays").tag(nil as String?)
                            ForEach(store.outputs) { output in Text(output.name).tag(Optional(output.id)) }
                        }
                        .pickerStyle(.menu).labelsHidden().accessibilityLabel("Display to configure")
                        Spacer()
                        Button { run("open_workspace_view", ["view": "themes"]) } label: {
                            Label("Edit themes", systemImage: "paintbrush")
                        }.buttonStyle(DeskControl())
                    }
                    if let output = focusedOutput {
                        DisplayLookSettings(store: store, output: output, run: run)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 248), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                            ForEach(store.outputs) { output in
                                DisplayLookSettings(store: store, output: output, run: run)
                            }
                        }
                    }
                    DeskRule()
                    savedLooks
                }
                .padding(16)
                .frame(maxWidth: 1020)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Desk.canvas)
        .foregroundStyle(Desk.primary)
    }

    private var savedLooks: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Saved Looks").font(.headline)
                Spacer()
                Button { run("open_workspace_form", DeskSheet.saveLook.commandFields) } label: {
                    Label("Save current Look", systemImage: "plus")
                }.buttonStyle(DeskControl())
            }
            if store.lookPresets.isEmpty {
                Text("Save a Look to recall the playback, layers and theme for all your displays together.")
                    .font(.callout).foregroundStyle(Desk.secondary)
            } else {
                ForEach(store.lookPresets) { preset in
                    HStack {
                        Text(preset.name).font(.callout).lineLimit(2)
                        Spacer()
                        if store.activeLookPresetID == preset.id {
                            Label("Active", systemImage: "checkmark").font(.caption).foregroundStyle(Desk.next)
                        } else {
                            Button("Apply") { run("apply_look_preset", ["preset_id": preset.id]) }
                                .buttonStyle(DeskControl())
                                .accessibilityLabel("Apply " + preset.name)
                        }
                        Menu {
                            Button("Update with current settings") {
                                run("save_look_preset", ["preset_id": preset.id, "name": preset.name])
                            }
                            Button("Rename…") { run("open_workspace_form", DeskSheet.renameLook(preset).commandFields) }
                            Divider()
                            Button("Delete Look", role: .destructive) {
                                run("delete_look_preset", ["preset_id": preset.id])
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .fixedSize()
                        .deskIcon("Options for " + preset.name)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Desk.panel, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }
}

private struct DisplayLookSettings: View {
    let store: StudioStore
    let output: StudioOutput
    let run: DeskRun
    @ObservedObject private var navigation = DeskNavigation.shared
    @ObservedObject private var chooser = DeskNavigation.shared.displayThemeChooser

    private enum ThemeChoice: Hashable { case inherited, original, custom(String) }

    private var followsService: Binding<Bool> {
        Binding(get: { output.displayLook.followsService }, set: { change(["follows_service": $0]) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "display").foregroundStyle(Desk.accent)
                Text(output.name).font(.headline)
                Spacer()
                Menu {
                    let others = store.outputs.filter { $0.id != output.id }
                    if !others.isEmpty {
                        Menu("Copy settings from") {
                            ForEach(others) { source in
                                Button(source.name) {
                                    run("copy_output_look", ["source_output_id": source.id, "output_id": output.id])
                                }
                            }
                        }
                    }
                    Button("Reset this display to defaults") {
                        run("reset_output_look", ["output_id": output.id])
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.fixedSize().deskIcon("Look options for " + output.name)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    preview.frame(minWidth: 225)
                    controls.frame(minWidth: 245)
                }
                VStack(alignment: .leading, spacing: 12) {
                    preview
                    controls
                }
            }
        }
        .padding(12)
        .background(Desk.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Desk.edge))
    }

    private var preview: some View {
        let browsing = chooser.selection?.outputID == output.id
        let current = output.live != nil || output.hasContent || output.channels?.clearingMedia != nil
        let label = browsing ? "Theme preview" : (current ? "Current output" : "Selected slide preview")
        return Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                if browsing {
                    let candidate = store.presentationThemes.first { $0.id == chooser.selection?.themeID }
                    DisplayThemeArtwork(store: store, output: output, theme: candidate)
                } else if current {
                    LiveProgramView(output: output)
                } else if let slide = store.selectedSlide, let sample = try? store.lookPreview(outputID: output.id, slideID: slide.id) {
                    LiveProgramView(output: sample, animate: false, playsMedia: false)
                } else {
                    Text("No slide selected").font(.caption).foregroundStyle(Desk.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(alignment: .topLeading) {
                Text(label)
                    .font(Desk.font(size: 10, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                    .padding(5)
            }
            .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Playback for " + output.name, selection: followsService) {
                Text("Follow service").tag(true)
                Text("Independent").tag(false)
            }.pickerStyle(.segmented).labelsHidden()
            defaultTheme
            themeOverrides
            DeskRule()
            HStack {
                SectionCaption(label: "Included layers")
                Spacer()
                Menu {
                    Button("All layers") { setLayers(LiveChannel.allCases) }
                    Button("Everything except Media") { setLayers(LiveChannel.allCases.filter { $0 != .media }) }
                    Button("Slide only") { setLayers([.slide]) }
                    Button("Media only") { setLayers([.media]) }
                } label: {
                    Text("Choose layers").font(.caption)
                }
                .fixedSize().accessibilityLabel("Choose layers for " + output.name)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(LiveChannel.allCases) { layer in
                    Toggle(isOn: layerBinding(layer)) {
                        HStack(spacing: 4) {
                            Image(systemName: output.displayLook.visibleLayers.contains(layer) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(output.displayLook.visibleLayers.contains(layer) ? Desk.accent : Desk.quiet)
                            Text(layer.title)
                        }
                        .font(Desk.font(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .toggleStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel(layer.title + " on " + output.name)
                }
            }
        }
    }

    private var defaultTheme: some View {
        let name = store.presentationThemes.first { $0.id == output.displayLook.themeID }?.name ?? "Use slide design"
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Default theme") {
                Button {
                    let command = chooser.selection?.outputID == output.id ? "close_display_theme_chooser" : "open_display_theme_chooser"
                    run(command, ["output_id": output.id])
                } label: {
                    Label(name, systemImage: "rectangle.grid.2x2").lineLimit(1)
                }.buttonStyle(DeskControl())
                .deskIcon("Browse default theme previews for " + output.name)
                .accessibilityValue(name)
            }.font(.callout)
            if let selection = chooser.selection, selection.outputID == output.id {
                DisplayThemeChooser(store: store, output: output, selection: selection, run: run)
            }
        }
    }

    private var themeOverrides: some View {
        DisclosureGroup(isExpanded: Binding(get: { navigation.expandedLookThemeOutputs.contains(output.id) }, set: { expanded in
            run("set_look_theme_overrides_expanded", ["output_id": output.id, "expanded": expanded])
        })) {
            VStack(spacing: 7) {
                ForEach(ItemKind.allCases, id: \.rawValue) { kind in
                    LabeledContent(kind.rawValue.capitalized) {
                        Picker(kind.rawValue.capitalized + " theme for " + output.name, selection: themeOverride(for: kind)) {
                            Text("Use default theme").tag(ThemeChoice.inherited)
                            Text("Use slide design").tag(ThemeChoice.original)
                            ForEach(store.presentationThemes) { theme in
                                Text(theme.name).tag(ThemeChoice.custom(theme.id))
                            }
                        }.pickerStyle(.menu).labelsHidden()
                    }
                }
            }.padding(.top, 7)
        } label: {
            HStack {
                Text("Themes by content")
                Spacer(minLength: 3)
                if !output.displayLook.themeOverrides.isEmpty {
                    Text("\(output.displayLook.themeOverrides.count)").monospacedDigit().foregroundStyle(Desk.accent)
                }
            }
        }
        .font(.callout)
        .accessibilityIdentifier("look-theme-overrides-" + output.id)
    }

    private func themeOverride(for kind: ItemKind) -> Binding<ThemeChoice> {
        Binding(get: {
            guard let theme = output.displayLook.themeOverrides[kind.rawValue] else { return .inherited }
            return theme.isEmpty ? .original : .custom(theme)
        }, set: { choice in
            var arguments: JSONRecord = ["output_id": output.id, "kind": kind.rawValue]
            switch choice {
            case .inherited: arguments["mode"] = "inherit"
            case .original: arguments["mode"] = "original"
            case .custom(let id):
                arguments["mode"] = "theme"
                arguments["theme_id"] = id
            }
            run("set_output_theme_override", arguments)
        })
    }

    private func layerBinding(_ layer: LiveChannel) -> Binding<Bool> {
        Binding(get: { output.displayLook.visibleLayers.contains(layer) }, set: { include in
            var layers = output.displayLook.visibleLayers
            if include { layers.insert(layer) } else { layers.remove(layer) }
            setLayers(LiveChannel.allCases.filter(layers.contains))
        })
    }

    private func setLayers(_ layers: [LiveChannel]) {
        change(["visible_layers": layers.map(\.rawValue)])
    }

    private func change(_ settings: JSONRecord) {
        var arguments = settings
        arguments["output_id"] = output.id
        run("set_output_look", arguments)
    }
}
