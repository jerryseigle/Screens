import Foundation

/// Settings for this device's physical or virtual output, separate from the content sent to it.
struct OutputLook: Equatable, Codable {
    var followsService = true
    var visibleLayers = Set(LiveChannel.allCases)
    var themeID: String?
    /// Missing entries inherit the display theme. An empty ID explicitly keeps the original slide design.
    var themeOverrides: [String: String] = [:]

    private enum CodingKeys: String, CodingKey { case followsService, visibleLayers, themeID, themeOverrides }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        followsService = try values.decodeIfPresent(Bool.self, forKey: .followsService) ?? true
        visibleLayers = try values.decodeIfPresent(Set<LiveChannel>.self, forKey: .visibleLayers) ?? Set(LiveChannel.allCases)
        themeID = try values.decodeIfPresent(String.self, forKey: .themeID)
        themeOverrides = try values.decodeIfPresent([String: String].self, forKey: .themeOverrides) ?? [:]
    }

    func effectiveThemeID(for kind: ItemKind?) -> String? {
        if let kind, let override = themeOverrides[kind.rawValue] { return override.isEmpty ? nil : override }
        return themeID
    }

    func referencesTheme(_ id: String) -> Bool { themeID == id || themeOverrides.values.contains(id) }

    var record: JSONRecord {
        var result: JSONRecord = ["follows_service": followsService, "theme_overrides": themeOverrides,
                                  "visible_layers": LiveChannel.allCases.filter(visibleLayers.contains).map(\.rawValue)]
        result["theme_id"] = themeID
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
            (look.themeID.map(themes.contains) ?? true) && look.themeOverrides.allSatisfy { key, id in
                ItemKind(rawValue: key) != nil && (id.isEmpty || themes.contains(id))
            }
        }) else {
            throw StudioError("A display Look references a missing presentation theme.")
        }
    }

    /// Project the signal at the display edge. Filtering a layer never clears its source.
    func effectiveOutput(_ source: StudioOutput) -> StudioOutput {
        guard let look = source.look else { return source }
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
        if !look.visibleLayers.contains(.media) {
            result.channels?.media = nil
            result.channels?.mediaSourceSlideID = nil
            result.channels?.clearingMedia = nil
            result.live?.mediaHidden = true
        }
        if !look.visibleLayers.contains(.overlay) {
            result.channels?.overlayText = nil
            result.channels?.overlayImage = nil
        }
        if !look.visibleLayers.contains(.message) { result.channels?.message = nil }
        if !look.visibleLayers.contains(.announcement) {
            result.channels?.announcement = nil
        } else if let announcement = source.channels?.announcement {
            result.channels?.announcement = styled(announcement, as: .announcement)
        }
        if !look.visibleLayers.contains(.stage) { result.channels?.stage = nil }
        if !look.visibleLayers.contains(.audio) { result.channels?.audio = nil }
        return result
    }
}
