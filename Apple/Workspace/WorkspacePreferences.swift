import Foundation

enum ScreensPreferences {
    static let current: UserDefaults = {
        guard ProcessInfo.processInfo.arguments.contains("--screens-ui-test") else { return .standard }
        let suite = "com.churchpolished.screens.ui-test"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }()
}

enum WorkspacePreference: String, CaseIterable {
    case transparency = "show_transparency"
    case compactSlides = "compact_slides"
    case backgrounds = "show_backgrounds"
    case phoneBackgrounds = "show_phone_backgrounds"

    var key: String { "studio.workspace." + rawValue }
    var initial: Bool { self == .transparency }

    var purpose: String {
        switch self {
        case .transparency: return "Use a transparency grid behind draft song lyrics."
        case .compactSlides: return "Use smaller slide thumbnails. On a phone, use a thumbnail grid in place of the cue list."
        case .backgrounds: return "Open the on-demand media browser on the operator workspace."
        case .phoneBackgrounds: return "Open the on-demand media browser on the operator workspace."
        }
    }
}

@MainActor
enum WorkspacePreferences {
    static func register(in store: StudioStore) {
        let options = WorkspacePreference.allCases
        let result = CommandField.structure(options.map { CommandField($0.rawValue, "boolean", $0.purpose) })
        let settings = ScreensPreferences.current
        func values() -> JSONRecord {
            [WorkspacePreference.transparency.rawValue: settings.object(forKey: WorkspacePreference.transparency.key) as? Bool ?? true,
             WorkspacePreference.compactSlides.rawValue: SlideViewSettings.shared.isCompact,
             WorkspacePreference.backgrounds.rawValue: DeskNavigation.shared.mediaOpen,
             WorkspacePreference.phoneBackgrounds.rawValue: DeskNavigation.shared.mediaOpen]
        }
        store.registerNativeTool(name: "get_workspace_preferences", description: "Read the operator's slide view preferences.",
                                 inputs: CommandField.structure([]), outputSchema: result, readOnly: true) { _ in values() }
        let fields = [
            CommandField("name", "string", "The workspace preference to change.", choices: options.map(\.rawValue)),
            CommandField("enabled", "boolean", "Whether to enable this preference.")
        ]
        store.registerNativeTool(name: "set_workspace_preference", description: "Change one workspace view preference. Audience displays keep playing.",
                                 inputs: CommandField.structure(fields), outputSchema: result) { [weak store] args in
            guard let name = args["name"] as? String, let preference = WorkspacePreference(rawValue: name),
                  let value = args["enabled"] as? Bool else { throw StudioError("Choose a workspace preference and a Boolean value.") }
            switch preference {
            case .compactSlides:
                try store?.perform("set_slide_view", ["zoom": value ? SlideGridScale.compactZoom : SlideViewSettings.shared.defaultZoom,
                                                       "layout": value ? "grid" : "automatic"])
            case .backgrounds, .phoneBackgrounds:
                try store?.perform("show_media_browser", ["visible":value])
            case .transparency: break
            }
            settings.set(value, forKey: preference.key)
            return values()
        }
    }
}
