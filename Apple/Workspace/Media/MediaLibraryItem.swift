import Foundation

/// A playable item in the service's Media browser, including the bundled artwork.
enum MediaLibraryItem: Identifiable {
    case asset(MediaAsset)
    case theme(SlideTheme)

    static func items(in service: ServicePlan) -> [Self] {
        service.media.map(Self.asset) + SlideTheme.allCases.map(Self.theme)
    }

    var id: String {
        switch self {
        case .asset(let asset): return asset.id
        case .theme(let theme): return "theme:" + theme.rawValue
        }
    }

    var name: String {
        switch self {
        case .asset(let asset): return asset.name
        case .theme(let theme): return theme.rawValue.capitalized
        }
    }

    var symbol: String {
        if case .asset(let asset) = self, asset.isMovie { return "film" }
        return "photo"
    }

    var commandFields: JSONRecord {
        switch self {
        case .asset(let asset): return ["media_id": asset.id]
        case .theme(let theme): return ["theme": theme.rawValue]
        }
    }

    func playbackFields(on outputID: String) -> JSONRecord {
        var fields = commandFields
        fields["output_id"] = outputID
        return fields
    }

    static func playingID(on output: StudioOutput?) -> String? {
        guard let cue = output?.visibleMedia else { return nil }
        return cue.backgroundMedia?.id ?? Self.theme(cue.slide.theme).id
    }
}
