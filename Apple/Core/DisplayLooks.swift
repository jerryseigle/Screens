import Foundation

/// Settings for this device's physical or virtual output, separate from the content sent to it.
struct OutputLook: Equatable, Codable {
    var followsService = true
    var visibleLayers = Set(LiveChannel.allCases)
    var themeID: String?
    /// Missing entries inherit the display theme. An empty ID explicitly keeps the original slide design.
    var themeOverrides: [String: String] = [:]
    /// A stage layout from the Stage layouts gallery. The display shows it instead of the audience picture.
    var stageLayoutID: String?
    /// While a song is live, leave out the Media and Video layers, so a stream key or lower third shows only the words.
    var wordsOnlyForSongs = false

    private enum CodingKeys: String, CodingKey { case followsService, visibleLayers, themeID, themeOverrides, stageLayoutID, wordsOnlyForSongs, hasVideoLayer }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        followsService = try values.decodeIfPresent(Bool.self, forKey: .followsService) ?? true
        // Read by name, so a layer that no longer exists (the old Stage layer) is skipped instead of failing the Look.
        visibleLayers = try values.decodeIfPresent([String].self, forKey: .visibleLayers).map { Set($0.compactMap(LiveChannel.init(rawValue:))) } ?? Set(LiveChannel.allCases)
        // A Look saved before the Video layer existed shows cameras where it showed media, since cameras played there.
        if try values.decodeIfPresent(Bool.self, forKey: .hasVideoLayer) != true, visibleLayers.contains(.media) { visibleLayers.insert(.video) }
        themeID = try values.decodeIfPresent(String.self, forKey: .themeID)
        themeOverrides = try values.decodeIfPresent([String: String].self, forKey: .themeOverrides) ?? [:]
        stageLayoutID = try values.decodeIfPresent(String.self, forKey: .stageLayoutID)
        wordsOnlyForSongs = try values.decodeIfPresent(Bool.self, forKey: .wordsOnlyForSongs) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(followsService, forKey: .followsService)
        try values.encode(visibleLayers, forKey: .visibleLayers)
        try values.encodeIfPresent(themeID, forKey: .themeID)
        try values.encode(themeOverrides, forKey: .themeOverrides)
        try values.encodeIfPresent(stageLayoutID, forKey: .stageLayoutID)
        try values.encode(wordsOnlyForSongs, forKey: .wordsOnlyForSongs)
        try values.encode(true, forKey: .hasVideoLayer)
    }

    func effectiveThemeID(for kind: ItemKind?) -> String? {
        if let kind, let override = themeOverrides[kind.rawValue] { return override.isEmpty ? nil : override }
        return themeID
    }

    func referencesTheme(_ id: String) -> Bool { themeID == id || themeOverrides.values.contains(id) || stageLayoutID == id }

    var record: JSONRecord {
        var result: JSONRecord = ["follows_service": followsService, "theme_overrides": themeOverrides,
                                  "visible_layers": LiveChannel.allCases.filter(visibleLayers.contains).map(\.rawValue)]
        result["theme_id"] = themeID
        result["stage_layout_id"] = stageLayoutID
        result["words_only_for_songs"] = wordsOnlyForSongs
        return result
    }
}

struct DisplayLookPreset: Identifiable, Equatable, Codable {
    var id = UUID().uuidString
    var name: String
    var settings: [String: OutputLook]

    var record: JSONRecord {
        ["preset_id": id, "name": name, "outputs": settings.mapValues(\.record)]
    }
}

extension StudioOutput {
    var displayLook: OutputLook { look ?? OutputLook() }
}

extension StudioSession {
    func lookPreview(outputID: String, slideID: String) throws -> StudioOutput {
        var preview = self
        let i = try preview.take(slideID: slideID, outputID: outputID, backgroundOnly: false)
        return preview.effectiveOutput(preview.outputs[i])
    }

    func usesPresentationTheme(_ id: String) -> Bool {
        outputs.contains { $0.look?.referencesTheme(id) == true }
            || (savedLooks ?? []).contains { $0.settings.values.contains { $0.referencesTheme(id) } }
    }

    mutating func removeLookSettings(for outputID: String) {
        guard var presets = savedLooks else { return }
        for index in presets.indices { presets[index].settings[outputID] = nil }
        savedLooks = presets
    }

    func validateDisplayLooks() throws {
        let presets = savedLooks ?? []
        let ids = Set(presets.map(\.id))
        guard ids.count == presets.count,
              activeLookPresetID.map(ids.contains) ?? true else {
            throw StudioError("The saved Look presets have invalid identifiers.")
        }
        for preset in presets {
            try StudioValidation.name(preset.id, "Look preset ID")
            try StudioValidation.name(preset.name, "Look preset name")
        }
        let themes = Set(availablePresentationThemes.map(\.id))
        let looks = outputs.compactMap(\.look) + presets.flatMap { $0.settings.values }
        guard looks.allSatisfy({ look in
            (look.themeID.map(themes.contains) ?? true) && (look.stageLayoutID.map(themes.contains) ?? true) && look.themeOverrides.allSatisfy { key, id in
                ItemKind(rawValue: key) != nil && (id.isEmpty || themes.contains(id))
            }
        }) else {
            throw StudioError("A display Look references a missing presentation theme.")
        }
    }

    /// Project the signal at the display edge. Filtering a layer never clears its source.
    func effectiveOutput(_ source: StudioOutput) -> StudioOutput {
        // The stage message is private to the stage: only a display showing a stage layout draws it.
        guard let look = source.look else { return applyingScreenTransitions(source.withoutStageMessage) }
        func styled(_ cue: LiveCue, as kind: ItemKind?) -> LiveCue {
            guard let id = look.effectiveThemeID(for: kind),
                  let theme = availablePresentationThemes.first(where: { $0.id == id }) else { return cue }
            return theme.applying(to: cue)
        }
        var result = source
        if !look.visibleLayers.contains(.slide) {
            result.live?.backgroundOnly = true
        } else if let cue = source.visibleForeground {
            result.live = styled(cue, as: cue.itemKind)
        }
        let songWordsOnly = look.wordsOnlyForSongs && (source.live?.itemKind == .song && source.live?.backgroundOnly == false)
        if !look.visibleLayers.contains(.media) || songWordsOnly {
            result.channels?.media = nil
            result.channels?.mediaSourceSlideID = nil
            result.channels?.clearingMedia = nil
            result.live?.mediaHidden = true
        }
        if !look.visibleLayers.contains(.video) || songWordsOnly {
            result.channels?.video = nil
            result.channels?.clearingVideo = nil
        }
        if !look.visibleLayers.contains(.overlay) {
            result.channels?.overlayText = nil
            result.channels?.overlayImage = nil
            result.channels?.overlays = nil
        }
        if !look.visibleLayers.contains(.message) { result.channels?.message = nil }
        if !look.visibleLayers.contains(.announcement) {
            result.channels?.announcement = nil
        } else if let announcement = source.channels?.announcement {
            result.channels?.announcement = styled(announcement, as: .announcement)
        }
        if look.stageLayoutID == nil { result = result.withoutStageMessage }
        if !look.visibleLayers.contains(.audio) { result.channels?.audio = nil }
        return applyingScreenTransitions(result)
    }

    /// A display's own transitions win over the show's, the presentation's and the slide's.
    private func applyingScreenTransitions(_ original: StudioOutput) -> StudioOutput {
        var source = original
        // Objects waiting for a Next press stay off screen until their build comes.
        if let cue = source.live, let builds = cue.slide.builds, !builds.isEmpty {
            let waiting = Set(builds.dropFirst(cue.buildStep ?? 0).flatMap(\.objectIDs))
            source.live?.slide.objects.removeAll { waiting.contains($0.id) }
        }
        guard let settings = show?.outputSettings[source.id], settings.slideTransition != nil || settings.mediaTransition != nil else { return source }
        var result = source
        func override(_ cue: inout LiveCue?, slide: TransitionSpec?, media: TransitionSpec?) {
            guard cue != nil else { return }
            var overrides = cue?.transitionOverrides ?? CueTransitionOverrides()
            if let slide { overrides.slide = slide }
            if let media { overrides.media = media }
            cue?.transitionOverrides = overrides
        }
        override(&result.live, slide: settings.slideTransition, media: settings.mediaTransition)
        if result.channels != nil {
            override(&result.channels!.announcement, slide: settings.slideTransition, media: nil)
            override(&result.channels!.media, slide: nil, media: settings.mediaTransition)
        }
        return result
    }
}
