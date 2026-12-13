import SwiftUI

/// What a display is used for (the audience, who see the service, or the stage, where a layout shows the band or
/// speaker live information and the stage message), and right under it what the display shows: its Look, or a stage
/// screen's layout. The role is set once here; the Look and the layout open from here and from the display's card.
struct DisplayRoleRow: View {
    @ObservedObject var store: StudioStore
    let output: StudioOutput
    let run: DeskRun

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingRow(title: "Used for", detail: output.isStageScreen
                       ? "Shows a stage layout and the stage message to the band or speaker."
                       : "Shows the service to the audience.") {
                Picker("Used for", selection: Binding(get: { output.isStageScreen ? "stage" : "audience" },
                                                      set: { run("set_display_role", ["output_id": output.id, "role": $0]) })) {
                    Text("Audience").tag("audience")
                    Text("Stage screen").tag("stage")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("display-role-" + output.id)
            }
            if output.isStageScreen {
                SettingRow(title: "Stage layout", detail: "What the band or speaker sees. Make and change layouts in the stage designer.") {
                    StageLayoutPicker(store: store, output: output, run: opening)
                }
            } else {
                SettingRow(title: "Look", detail: lookSummary) {
                    Button("Look…") { opening("open_workspace_view", ["view": "looks", "look_output_id": output.id]) }
                        .buttonStyle(DeskControl())
                        .help("Choose what " + output.name + " shows: playback, layers and theme")
                        .accessibilityIdentifier("display-look-" + output.id)
                }
            }
        }
    }

    /// What the display's Look does now, in a few words.
    private var lookSummary: String {
        let look = output.displayLook
        let theme = store.presentationThemes.first { $0.id == look.themeID }?.name ?? "the slide design"
        let layers = look.visibleLayers.count == LiveChannel.allCases.count ? "every layer" : "\(look.visibleLayers.count) of \(LiveChannel.allCases.count) layers"
        return (look.followsService ? "Follows the service" : "Plays on its own") + " with " + theme + " and " + layers + "."
    }

    /// Runs a command that opens a page or the stage designer in the operator window, then brings that window forward,
    /// since on a Mac this row sits in the Settings window.
    private func opening(_ command: String, _ arguments: [String: Any]) {
        run(command, arguments)
        #if os(macOS)
        if command.hasPrefix("open_") { OperatorInterface.bringForward() }
        #endif
    }
}

/// A display's own settings in Display setup: test patterns, screen shaping, its own transitions, NDI and SDI output,
/// and its size.
struct OutputExtras: View {
    @ObservedObject var store: StudioStore
    let output: StudioOutput
    let run: DeskRun
    @ObservedObject private var workspace = ShowWorkspace.shared

    private var settings: OutputSettings { store.showSetup.outputSettings[output.id] ?? OutputSettings() }

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { workspace.expandedDisplaySettings.contains(output.id) },
                                            set: { run("set_display_settings_expanded", ["output_id": output.id, "expanded": $0]) })) {
            VStack(alignment: .leading, spacing: 4) {
                SettingRow(title: "Test pattern", detail: "Drawn over everything on this display. Clear All takes it down.") {
                    Picker("", selection: Binding(get: { store.showLive.testPatterns[output.id]?.kind.rawValue ?? "off" }, set: { run("set_test_pattern", ["output_id": output.id, "pattern": $0]) })) {
                        Text("Off").tag("off")
                        ForEach(TestPattern.Kind.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }.frame(width: 170)
                }
                DeskRule()
                shaping
                DeskRule()
                transitions
                DeskRule()
                outputs
            }
            .padding(.top, 8)
        } label: {
            Text("More display settings").font(Desk.font(size: 12, weight: .semibold))
        }
    }

    private var shaping: some View {
        let shape = settings.shape
        func set(_ fields: JSONRecord) { var args = fields; args["output_id"] = output.id; run("set_screen_shape", args) }
        return VStack(alignment: .leading, spacing: 4) {
            SectionCaption(label: "Screen shape")
            SettingRow(title: "Shown part", detail: "Left, top, width and height as percentages: two projectors sharing a wide picture each show part of it.") {
                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { index in
                        let values = [shape.regionX, shape.regionY, shape.regionWidth, shape.regionHeight]
                        NumberField(value: values[index] * 100, width: 44) { number in
                            var next = values; next[index] = max(0, min(100, number)) / 100
                            set(["region": next])
                        }
                    }
                }
            }
            SettingRow(title: "Soft edges", detail: "Where projectors overlap: left, right, top and bottom, as percentages.") {
                HStack(spacing: 4) {
                    NumberField(value: shape.blendLeft * 100, width: 40) { set(["blend_left": max(0, min(50, $0)) / 100]) }
                    NumberField(value: shape.blendRight * 100, width: 40) { set(["blend_right": max(0, min(50, $0)) / 100]) }
                    NumberField(value: shape.blendTop * 100, width: 40) { set(["blend_top": max(0, min(50, $0)) / 100]) }
                    NumberField(value: shape.blendBottom * 100, width: 40) { set(["blend_bottom": max(0, min(50, $0)) / 100]) }
                }
            }
            SettingRow(title: "Edge curve", detail: "About 2.2 for most projectors.") {
                Slider(value: Binding(get: { shape.blendGamma }, set: { set(["blend_gamma": $0]) }), in: 0.5...4).frame(width: 160)
            }
            SettingRow(title: "Rounded corners") { NumberField(value: shape.cornerRadius, width: 50) { set(["corner_radius": max(0, min(540, $0))]) } }
            SettingRow(title: "Mask picture", detail: "White shows the picture, black hides it, for LED walls of any shape.") {
                Picker("", selection: Binding(get: { shape.mask?.id ?? "" }, set: { set(["mask_media_id": $0]) })) {
                    Text("None").tag("")
                    ForEach(store.service.media.filter { !$0.isMovie }) { Text($0.name).tag($0.id) }
                }.frame(width: 170)
            }
            HStack {
                Toggle("Mirror", isOn: Binding(get: { shape.flipHorizontal }, set: { set(["flip_horizontal": $0]) }))
                Toggle("Upside down", isOn: Binding(get: { shape.flipVertical }, set: { set(["flip_vertical": $0]) }))
                Spacer()
                Button("Reset shape") { set(["reset": true]) }.buttonStyle(DeskControl()).disabled(shape.isPlain)
            }.font(Desk.font(size: 12))
        }
    }

    private var transitions: some View {
        func pick(_ kind: String, _ spec: TransitionSpec?) -> some View {
            Picker("", selection: Binding(get: { spec?.kind.rawValue ?? "" }, set: { value in
                if value.isEmpty { run("set_output_transitions", ["output_id": output.id, "inherit": [kind]]) }
                else { run("set_output_transitions", ["output_id": output.id, kind: ["kind": value, "duration": spec?.duration ?? 0.5]]) }
            })) {
                Text("Like the others").tag("")
                ForEach(CueTransition.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
            }.frame(width: 160)
        }
        return VStack(alignment: .leading, spacing: 4) {
            SettingRow(title: "This display's slide transition", detail: "Wins over the show's, the presentation's and the slide's.") { pick("slide", settings.slideTransition) }
            SettingRow(title: "This display's media transition") { pick("media", settings.mediaTransition) }
        }
    }

    private var outputs: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingRow(title: "Send over NDI", detail: NDIRuntime.shared.available ? "Other computers see \u{201C}Screens \(settings.ndi.name.ifEmpty(output.name))\u{201D}." : "NDI is not installed. See Library for what is needed.") {
                HStack {
                    Toggle("Transparent", isOn: Binding(get: { settings.ndi.alpha }, set: { run("set_ndi_output", ["output_id": output.id, "enabled": settings.ndi.enabled, "alpha": $0]) })).font(Desk.font(size: 11.5))
                    Toggle("", isOn: Binding(get: { settings.ndi.enabled }, set: { run("set_ndi_output", ["output_id": output.id, "enabled": $0]) })).labelsHidden()
                }
            }
            SettingRow(title: "Send over SDI", detail: SDIOutputs.makeBridge == nil ? "Needs Blackmagic's Desktop Video SDK built in." : "Blackmagic DeckLink or UltraStudio.") {
                HStack {
                    Picker("", selection: Binding(get: { settings.sdi.keying.rawValue }, set: { run("set_sdi_output", ["output_id": output.id, "enabled": settings.sdi.enabled, "keying": $0]) })) {
                        Text("Picture").tag("none"); Text("Card's keyer").tag("internal"); Text("Fill and key").tag("fill_and_key")
                    }.frame(width: 130)
                    Toggle("", isOn: Binding(get: { settings.sdi.enabled }, set: { run("set_sdi_output", ["output_id": output.id, "enabled": $0]) })).labelsHidden()
                }
            }
        }
    }
}

/// Canvases in Display setup: one picture spread across several displays.
struct CanvasesSection: View {
    @ObservedObject var store: StudioStore
    let run: DeskRun
    @ObservedObject private var choices = ScreenChoices.shared
    private var chosen: [String] { choices.canvasDisplayIDs }

    var body: some View {
        DeskSection(title: "Canvases", detail: "Spread one picture across several displays, such as LED walls side by side") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(store.showSetup.canvases) { canvas in
                    HStack {
                        Text(canvas.name).font(Desk.font(size: 12.5, weight: .semibold))
                        Text("\(canvas.width) × \(canvas.height) · " + canvas.slices.compactMap { slice in store.ownOutputs.first { $0.id == slice.outputID }?.name }.joined(separator: ", "))
                            .font(Desk.font(size: 11)).foregroundStyle(Desk.secondary)
                        Spacer()
                        Toggle("Spread media", isOn: Binding(get: { canvas.spans }, set: { run("update_canvas", ["canvas_id": canvas.id, "spans": $0]) })).font(Desk.font(size: 11.5))
                        Button { run("delete_canvas", ["canvas_id": canvas.id]) } label: { Image(systemName: "trash") }.buttonStyle(DeskIconButton(tint: Desk.live)).deskIcon("Delete canvas")
                    }
                }
                HStack {
                    Menu(chosen.isEmpty ? "Choose displays, left to right" : chosen.compactMap { id in store.ownOutputs.first { $0.id == id }?.name }.joined(separator: ", ")) {
                        ForEach(store.ownOutputs) { output in
                            MenuCheckChoice(title: output.name, checked: chosen.contains(output.id)) { run("set_canvas_displays", ["output_ids": chosen.contains(output.id) ? chosen.filter { $0 != output.id } : chosen + [output.id]]) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize()
                    Button("Make canvas") {
                        run("create_canvas", ["name": "Canvas \(store.showSetup.canvases.count + 1)", "output_ids": chosen])
                        run("set_canvas_displays", ["output_ids": []])
                    }.buttonStyle(DeskControl()).disabled(chosen.count < 2)
                }
            }.deskCard()
        }
    }
}
