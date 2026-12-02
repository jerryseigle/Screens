import Foundation

extension PresentationCommands {
    private static let followsServiceField = CommandField("follows_service", "boolean", "Receive service slide clicks and transport actions. Defaults to true. Direct sends always address one output.")
    private static let visibleLayersField = CommandField("visible_layers", "array", "Complete list of layers permitted to appear or play on this output. An empty list blocks all layers.",
                                                        items: ["type": "string", "enum": LiveChannel.allCases.map(\.rawValue)])
    private static let alternateThemeField = CommandField("theme_id", "string", "Optional alternate presentation theme ID for this output's slide text and layout.", required: false)
    private static let overridesField = CommandField("theme_overrides", schema: [
        "type": "object", "description": "Theme exceptions keyed by presentation kind. A missing kind uses the default display theme. An empty ID uses the original slide design.",
        "additionalProperties": ["type": "string"]
    ])
    private static let stageLayoutField = CommandField("stage_layout_id", "string", "A layout from list_stage_layouts. The display shows it instead of the audience picture. An empty string returns to the audience picture.", required: false)
    private static let wordsOnlyField = CommandField("words_only_for_songs", "boolean", "While a song is live, leave out the Media layer so this display shows only the words, for a stream key or lower thirds.", required: false)
    static let lookSchema = CommandField.structure([followsServiceField, visibleLayersField, alternateThemeField, overridesField, stageLayoutField, wordsOnlyField])
    private static let presetIDField = CommandField("preset_id", "string", "Stable ID from list_look_presets.")
    private static let presetNameField = CommandField("name", "string", "Name for this arrangement of displays.")
    private static let presetSchema = CommandField.structure([
        presetIDField, presetNameField,
        CommandField("outputs", schema: ["type": "object", "description": "Display IDs mapped to saved output settings.", "additionalProperties": lookSchema])
    ])

    static let displayLookCommands: [CommandDefinition] = [
        CommandDefinition("get_output_look_preview", "Preview a slide with an output’s current layer selection and alternate theme, without sending to the display. Other content already on the output appears in the preview.",
                          [outputID, slideID], result: wrap("output", outputSchema), readOnly: true) { state, args in
            let id = args.string("output_id")
            let i = try state.session.outputIndex(id)
            let output = try state.session.lookPreview(outputID: id, slideID: args.string("slide_id"))
            return ["output": try state.session.outputRecord(i, preview: output)]
        },
        CommandDefinition("get_output_look", "Read how this display follows the service, which layers are visible and which theme it uses.",
                          [outputID], result: wrap("look", lookSchema), readOnly: true) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            return ["look": state.session.outputs[i].displayLook.record]
        },
        CommandDefinition("set_output_look", "Immediately change the supplied display settings. Hidden layers keep their source content. An independent display accepts direct sends and skips shared service cues.",
                          [outputID, CommandField(followsServiceField.name, schema: followsServiceField.schema, required: false),
                           CommandField(visibleLayersField.name, schema: visibleLayersField.schema, required: false),
                           alternateThemeField, CommandField("use_slide_design", "boolean", "Set true to remove an alternate theme.", required: false),
                           stageLayoutField, wordsOnlyField],
                          result: wrap("look", lookSchema)) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            var look = state.session.outputs[i].displayLook
            if let follow = args.raw["follows_service"] as? Bool { look.followsService = follow }
            if let names = args.raw["visible_layers"] as? [String] {
                let layers = Set(names.compactMap(LiveChannel.init(rawValue:)))
                guard layers.count == names.count else { throw StudioError("List each visible layer only once.") }
                look.visibleLayers = layers
            }
            if let themeID = args.raw["theme_id"] as? String {
                guard !args.flag("use_slide_design"),
                      state.session.availablePresentationThemes.contains(where: { $0.id == themeID }) else {
                    throw StudioError("Choose one available presentation theme or use the original slide design.")
                }
                look.themeID = themeID
            } else if args.flag("use_slide_design") { look.themeID = nil }
            if let layout = args.raw["stage_layout_id"] as? String {
                if !layout.isEmpty { _ = try state.session.presentationTheme(layout) }
                look.stageLayoutID = layout.isEmpty ? nil : layout
            }
            if let wordsOnly = args.raw["words_only_for_songs"] as? Bool { look.wordsOnlyForSongs = wordsOnly }
            state.session.setLook(look, at: i)
            return ["look": look.record]
        },
        CommandDefinition("set_output_theme_override", "Choose the slide theme for one presentation kind on one display. Inherit uses the display's normal theme, original keeps the slide's design, and theme applies the specified theme ID.",
                          [outputID, kind(true), CommandField("mode", "string", "Theme choice for this kind.", choices: ["inherit", "original", "theme"]), alternateThemeField],
                          result: wrap("look", lookSchema)) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            var look = state.session.outputs[i].displayLook
            let kind = args.string("kind")
            let themeID = args.raw["theme_id"] as? String
            switch (args.string("mode"), themeID) {
            case ("inherit", nil): look.themeOverrides[kind] = nil
            case ("original", nil): look.themeOverrides[kind] = ""
            case ("theme", let id?) where state.session.availablePresentationThemes.contains(where: { $0.id == id }):
                look.themeOverrides[kind] = id
            default: throw StudioError("Supply an available theme ID only when choosing a specific theme.")
            }
            state.session.setLook(look, at: i)
            return ["look": look.record]
        },
        CommandDefinition("copy_output_look", "Give a display the same service-follow, layer and theme settings as another display. Each keeps its source content.",
                          [CommandField("source_output_id", "string", "Configured display to copy settings from."), outputID],
                          result: wrap("look", lookSchema)) { state, args in
            let source = try state.session.outputIndex(args.string("source_output_id"))
            let target = try state.session.outputIndex(args.string("output_id"))
            let look = state.session.outputs[source].displayLook
            state.session.setLook(look, at: target)
            return ["look": look.record]
        },
        CommandDefinition("reset_output_look", "Follow service clicks, show all layers and use the original slide design on one output.",
                          [outputID], result: wrap("look", lookSchema)) { state, args in
            let i = try state.session.outputIndex(args.string("output_id"))
            let look = OutputLook()
            state.session.setLook(look, at: i)
            return ["look": look.record]
        },
        CommandDefinition("list_look_presets", "List saved arrangements of displays and the active preset. An omitted active ID means the display settings are custom.",
                          [], result: CommandField.structure([
                            CommandField("presets", "array", "Saved display Looks.", items: presetSchema),
                            CommandField("active_preset_id", "string", "Current preset ID.", required: false)
                          ]), readOnly: true) { state, _ in
            var result: JSONRecord = ["presets": (state.session.savedLooks ?? []).map(\.record)]
            result["active_preset_id"] = state.session.activeLookPresetID
            return result
        },
        CommandDefinition("save_look_preset", "Save the current settings of all displays as a named Look. Supply an existing preset ID to replace it. The saved Look becomes active.",
                          [presetNameField, CommandField(presetIDField.name, schema: presetIDField.schema, required: false)],
                          result: wrap("preset", presetSchema)) { state, args in
            let existingID = args.raw["preset_id"] as? String
            let name = try state.session.lookName(args.string("name"), except: existingID)
            let settings = Dictionary(uniqueKeysWithValues: state.session.outputs.map { ($0.id, $0.displayLook) })
            let preset = DisplayLookPreset(id: existingID ?? UUID().uuidString, name: name, settings: settings)
            var presets = state.session.savedLooks ?? []
            if let existingID { presets[try state.session.lookPresetIndex(existingID)] = preset }
            else { presets.append(preset) }
            state.session.savedLooks = presets
            state.session.activeLookPresetID = preset.id
            return ["preset": preset.record]
        },
        CommandDefinition("apply_look_preset", "Apply a saved Look to all configured outputs. Displays added since the preset was saved get the default settings. The next service cue goes to the chosen followers.",
                          [presetIDField], result: wrap("preset", presetSchema)) { state, args in
            let i = try state.session.lookPresetIndex(args.string("preset_id"))
            guard let preset = state.session.savedLooks?[i] else { throw StudioError("Look preset unavailable.") }
            for index in state.session.outputs.indices {
                let look = preset.settings[state.session.outputs[index].id] ?? OutputLook()
                state.session.setLook(look, at: index)
            }
            state.session.activeLookPresetID = preset.id
            return ["preset": preset.record]
        },
        CommandDefinition("rename_look_preset", "Rename a saved display Look.", [presetIDField, presetNameField], result: ack) { state, args in
            let id = args.string("preset_id")
            let i = try state.session.lookPresetIndex(id)
            let name = try state.session.lookName(args.string("name"), except: id)
            state.session.savedLooks?[i].name = name
            return ["ok": true]
        },
        CommandDefinition("delete_look_preset", "Delete a named Look. Displays keep their current settings.",
                          [presetIDField], result: ack) { state, args in
            let id = args.string("preset_id")
            let i = try state.session.lookPresetIndex(id)
            state.session.savedLooks?.remove(at: i)
            if state.session.activeLookPresetID == id { state.session.activeLookPresetID = nil }
            return ["ok": true]
        }
    ]
}

extension StudioSession {
    mutating func setLook(_ look: OutputLook, at index: Int) {
        guard outputs[index].displayLook != look else { return }
        outputs[index].look = look == OutputLook() ? nil : look
        activeLookPresetID = nil
    }

    func lookPresetIndex(_ id: String) throws -> Int {
        guard let i = savedLooks?.firstIndex(where: { $0.id == id }) else { throw StudioError("Choose an existing Look preset.") }
        return i
    }

    func lookName(_ proposed: String, except id: String?) throws -> String {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        try StudioValidation.name(name, "Look preset name")
        guard !(savedLooks ?? []).contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw StudioError("A Look with that name already exists.")
        }
        return name
    }
}
