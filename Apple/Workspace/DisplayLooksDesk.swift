import SwiftUI

struct DisplayLooksDesk: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    let done: () -> Void
    @ObservedObject private var navigation = DeskNavigation.shared

    private var focusedOutput: StudioOutput? {
        // Opened from Settings › Displays, it can be another Mac's.
        (store.outputs + store.ownOutputs).first { $0.id == navigation.lookOutputID }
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
            DeskPageColumn(maxWidth: 1080, spacing: 20) {
                Picker("Display to configure", selection: displaySelection) {
                    Text("All displays").tag(nil as String?)
                    ForEach(store.outputs) { output in Text(output.name).tag(Optional(output.id)) }
                    if let focusedOutput, !store.outputs.contains(where: { $0.id == focusedOutput.id }) { Text(focusedOutput.name).tag(Optional(focusedOutput.id)) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize().accessibilityLabel("Display to configure")
                if let output = focusedOutput {
                    DisplayLookSettings(store: store, output: output, run: run)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 268), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                        ForEach(store.outputs) { output in
                            DisplayLookSettings(store: store, output: output, run: run)
                        }
                    }
                }
                savedLooks
            }
        }
        .foregroundStyle(Desk.primary)
    }

    private var savedLooks: some View {
        DeskSection(title: "Saved Looks", detail: "Recall the playback, layers and theme for all your displays together.") {
            Button { run("open_workspace_form", DeskSheet.saveLook.commandFields) } label: {
                Label("Save current Look", systemImage: "plus")
            }.buttonStyle(DeskControl())
        } content: {
            if store.lookPresets.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(Desk.quiet)
                    Text("No saved Looks yet.").font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .deskCard(padding: 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.lookPresets.enumerated()), id: \.element.id) { index, preset in
                        if index > 0 { DeskRule().padding(.leading, 14) }
                        HStack(spacing: 10) {
                            Image(systemName: "rectangle.3.group")
                                .foregroundStyle(store.activeLookPresetID == preset.id ? Desk.next : Desk.secondary)
                            Text(preset.name).font(Desk.font(size: 13, weight: .medium)).lineLimit(2)
                            Spacer()
                            if store.activeLookPresetID == preset.id {
                                DeskPill(text: "Active", color: Desk.next)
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
                                Image(systemName: "ellipsis").frame(width: 24, height: 24)
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .deskIcon("Options for " + preset.name)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                    }
                }
                .deskCard(padding: 0)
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

    private var followsService: Binding<Bool> {
        Binding(get: { output.displayLook.followsService }, set: { change(["follows_service": $0]) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(output.name).font(Desk.font(size: 15, weight: .semibold)).lineLimit(1)
                DeskPill(text: output.isStageScreen ? "Stage screen" : output.displayLook.followsService ? "Following" : "Independent",
                         color: output.isStageScreen ? Desk.secondary : output.displayLook.followsService ? Desk.accent : Desk.quiet)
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
                    Image(systemName: "ellipsis").frame(width: 24, height: 24)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().deskIcon("Look options for " + output.name)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    preview.frame(minWidth: 240)
                    controls.frame(minWidth: 260)
                }
                VStack(alignment: .leading, spacing: 14) {
                    preview
                    controls
                }
            }
        }
        .deskCard(padding: 14)
    }

    private var preview: some View {
        let browsing = chooser.selection?.outputID == output.id
        let current = output.isStageScreen || output.live != nil || output.hasContent || output.channels?.clearingMedia != nil
        let label = browsing ? "Theme preview" : (current ? "Current output" : "Selected slide preview")
        return Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                if browsing {
                    let candidate = store.presentationThemes.first { $0.id == chooser.selection?.themeID }
                    DisplayThemeArtwork(store: store, output: output, theme: candidate)
                } else if current {
                    OutputSurface(output: output)
                } else if let slide = store.selectedSlide, let sample = try? store.lookPreview(outputID: output.id, slideID: slide.id) {
                    OutputSurface(output: sample, animate: false, playsMedia: false)
                } else {
                    Text("No slide selected").font(.caption).foregroundStyle(Desk.secondary)
                }
            }
            .deskPreviewFrame()
            .overlay(alignment: .topLeading) {
                Text(label)
                    .font(Desk.font(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 7).padding(.vertical, 3.5)
                    .background(.black.opacity(0.66), in: Capsule())
                    .padding(7)
            }
            .accessibilityElement(children: .combine)
    }

    /// A stage screen shows a stage layout instead of the service, so its Look is that layout; an audience display's
    /// Look is its playback, theme and layers.
    @ViewBuilder private var controls: some View {
        if output.isStageScreen {
            VStack(alignment: .leading, spacing: 10) {
                SectionCaption(label: "Stage layout")
                StageLayoutPicker(store: store, output: output, run: run)
                Text("This is a stage screen, so it shows a stage layout and the stage message instead of the service.")
                    .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Display settings…") { run("open_workspace_view", ["view": "displays"]) }
                    .buttonStyle(.plain).font(Desk.font(size: 11, weight: .medium)).foregroundStyle(Desk.accent)
                    .help("Change what " + output.name + " is used for in Settings › Displays")
            }
        } else {
            audienceControls
        }
    }

    private var audienceControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Playback for " + output.name, selection: followsService) {
                Text("Follow service").tag(true)
                Text("Independent").tag(false)
            }.pickerStyle(.segmented).labelsHidden()
            defaultTheme
            themeOverrides
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionCaption(label: "Included layers")
                    Spacer()
                    Menu {
                        Button("All layers") { setLayers(LiveChannel.allCases) }
                        Button("Everything except Media") { setLayers(LiveChannel.allCases.filter { $0 != .media }) }
                        Button("Slide only") { setLayers([.slide]) }
                        Button("Media only") { setLayers([.media]) }
                    } label: {
                        Text("Choose layers").font(Desk.font(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Choose layers for " + output.name)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(LiveChannel.allCases) { layer in
                        let included = output.displayLook.visibleLayers.contains(layer)
                        Toggle(isOn: layerBinding(layer)) {
                            HStack(spacing: 6) {
                                Image(systemName: layer.symbol).font(Desk.font(size: 10.5, weight: .medium)).frame(width: 14)
                                Text(layer.title).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Desk.accent : Desk.quiet.opacity(0.7))
                            }
                            .font(Desk.font(size: 11.5, weight: .medium))
                            .foregroundStyle(included ? Desk.primary : Desk.secondary)
                            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .background(included ? Desk.selected.opacity(0.7) : .white.opacity(0.05), in: Desk.rounded(8))
                            .overlay { Desk.rounded(8).strokeBorder(included ? Desk.accent.opacity(0.35) : Desk.edge.opacity(0.5), lineWidth: 1) }
                            .contentShape(Rectangle())
                        }
                        .toggleStyle(.button)
                        .buttonStyle(.plain)
                        .accessibilityLabel(layer.title + " on " + output.name)
                    }
                }
            }
        }
    }

    private var defaultTheme: some View {
        let name = store.presentationThemes.first { $0.id == output.displayLook.themeID }?.name ?? "Use slide design"
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Button {
                    let command = chooser.selection?.outputID == output.id ? "close_display_theme_chooser" : "open_display_theme_chooser"
                    run(command, ["output_id": output.id])
                } label: {
                    Label(name, systemImage: "rectangle.grid.2x2").lineLimit(1)
                }.buttonStyle(DeskControl())
                .deskIcon("Browse default theme previews for " + output.name)
                .accessibilityValue(name)
            } label: {
                Text("Default theme").font(Desk.font(size: 12.5, weight: .medium))
            }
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
                        overrideMenu(for: kind)
                    }
                }
                Toggle("Words only during songs", isOn: Binding(get: { output.displayLook.wordsOnlyForSongs }, set: {
                    run("set_output_look", ["output_id": output.id, "words_only_for_songs": $0])
                }))
                .help("Leave out the Media layer while a song is live, for a stream key or lower thirds.")
                LabeledContent("Stage layout") {
                    Picker("", selection: Binding(get: { output.displayLook.stageLayoutID ?? "" }, set: { run("set_output_stage_layout", ["output_id": output.id, "layout_id": $0]) })) {
                        Text("Audience picture").tag("")
                        ForEach(store.presentationThemes(in: ShowGalleries.stage.id)) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 160)
                }
                LabeledContent("Lower thirds") {
                    Menu("New design") {
                        ForEach(["bar", "card", "clean"], id: \.self) { style in
                            Button(style.capitalized) {
                                // Songs and Scripture become lower thirds on this display; other slides keep their design.
                                run("create_lower_third", ["name": "Lower third " + style, "style": style, "output_id": output.id])
                            }
                        }
                    }.menuStyle(.borderlessButton).fixedSize()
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
        .font(Desk.font(size: 12.5, weight: .medium))
        .accessibilityIdentifier("look-theme-overrides-" + output.id)
    }

    private func overrideMenu(for kind: ItemKind) -> some View {
        let selected = output.displayLook.themeOverrides[kind.rawValue]
        let selectedName = selected.flatMap { id in store.presentationThemes.first { $0.id == id }?.name }
            ?? (selected == nil ? "Use default theme" : "Use slide design")
        return Menu {
            choice("Use default theme", kind: kind, id: nil)
            choice("Use slide design", kind: kind, id: "")
            Divider()
            ThemeGalleryMenus(store: store) { theme in
                choice(theme.name, kind: kind, id: theme.id)
            }
        } label: {
            Text(selectedName).lineLimit(1)
        }
        .accessibilityLabel(kind.rawValue.capitalized + " theme for " + output.name)
        .accessibilityValue(selectedName)
    }

    private func choice(_ name: String, kind: ItemKind, id: String?) -> some View {
        Button {
            var arguments: JSONRecord = ["output_id": output.id, "kind": kind.rawValue]
            switch id {
            case nil: arguments["mode"] = "inherit"
            case "": arguments["mode"] = "original"
            case let id?:
                arguments["mode"] = "theme"
                arguments["theme_id"] = id
            }
            run("set_output_theme_override", arguments)
        } label: {
            if output.displayLook.themeOverrides[kind.rawValue] == id {
                Label(name, systemImage: "checkmark").labelStyle(.titleAndIcon)
            } else {
                Text(name)
            }
        }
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
