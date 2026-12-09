import Foundation

/// Where a slide goes when it is taken for the service, saved on the slide so every way of taking it agrees:
/// a click, Next, auto-advance, a section shortcut, band following or a chatbot.
enum SlideDestination: String, Codable, CaseIterable {
    /// Every display following the service, stage screens included. This is every slide's starting choice.
    case all
    /// Only stage screens. The audience keeps the slide it has, as for a cue meant for the band.
    case stage

    var title: String {
        switch self {
        case .all: "Audience and stage"
        case .stage: "Stage only"
        }
    }
}

extension StudioSlide {
    /// A disabled slide stays in its presentation but never goes live; Next and auto-advance pass over it.
    var isDisabled: Bool { disabled == true }
    var isStageOnly: Bool { destination == .stage }

    /// Whether this slide is meant for a display, from its saved destination.
    func goes(to output: StudioOutput) -> Bool { !isStageOnly || output.isStageScreen }
}

extension ServiceItem {
    /// The first slide that can go live, passing over disabled slides.
    var firstPlayableSlide: StudioSlide? { slides.first { !$0.isDisabled } }
}

extension StudioSession {
    /// Refuses a disabled slide with a sentence that says how to show it.
    func requirePlayable(_ slide: StudioSlide) throws {
        guard slide.isDisabled else { return }
        throw StudioError("That slide is disabled. Choose Enable slide in its menu to show it.")
    }

    /// The IDs of disabled slides, so stepping through the service can pass over them quickly.
    var disabledSlideIDs: Set<String> {
        Set(service.items.flatMap { $0.slides.filter(\.isDisabled).map(\.id) })
    }
}
