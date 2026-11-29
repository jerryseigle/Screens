import Foundation

enum CueTransition: String, Codable, CaseIterable {
    case cut, dissolve, fade, push, reveal, wipe
    case fadeBlack = "fade_black"
    case fadeGray = "fade_gray"
    case fadeWhite = "fade_white"
    case iris, flip, door
    case doorWipe = "door_wipe"
    case squareWipe = "square_wipe"
    case moveIn = "move_in"
    case flyIn = "fly_in"
    case zoomIn = "zoom_in"
    case randomSquares = "random_squares"
    case randomPixels = "random_pixels"
    case waveDissolve = "wave_dissolve"
    case kaleidoscopeWipe = "kaleidoscope_wipe"

    var supportsDirection: Bool {
        switch self {
        case .push, .reveal, .wipe, .moveIn, .flyIn: true
        default: false
        }
    }

    var defaultDirection: TransitionDirection {
        switch self {
        case .wipe: .left
        case .flyIn: .topRight
        default: .right
        }
    }
}

enum TransitionDirection: String, Codable, CaseIterable {
    case topLeft = "top_left", top, topRight = "top_right"
    case left, center, right
    case bottomLeft = "bottom_left", bottom, bottomRight = "bottom_right"
}

struct TransitionSpec: Codable, Hashable {
    static let durations = 0.0...5.0
    var kind: CueTransition = .dissolve
    var duration: Double = 0.35
    var direction: TransitionDirection?

    var seconds: Double { kind == .cut ? 0 : duration }
    var effectiveDirection: TransitionDirection { direction ?? kind.defaultDirection }
    var record: JSONRecord {
        var result: JSONRecord = ["kind": kind.rawValue, "duration": duration]
        if let direction { result["direction"] = direction.rawValue }
        return result
    }

    func progress(at elapsed: TimeInterval) -> Double {
        guard seconds > 0 else { return 1 }
        let t = min(1, max(0, elapsed / seconds))
        return t * t * (3 - 2 * t)
    }

    func validate() throws {
        guard Self.durations.contains(duration) else {
            throw StudioError("Choose a transition duration from 0 through 5 seconds.")
        }
        if direction != nil && !kind.supportsDirection {
            throw StudioError("This transition does not have a direction.")
        }
    }
}

extension StudioSlide {
    func inheritedTransition(for channel: TransitionChannel, in item: ServiceItem, asset: MediaAsset?) -> TransitionSpec? {
        if channel == .media, let asset, asset.id == backgroundMediaID, let transition = asset.transition { return transition }
        return item.transitionOverrides?[channel]
    }

    func resolvedTransition(for channel: TransitionChannel, in item: ServiceItem, asset: MediaAsset?) -> TransitionSpec? {
        transitionOverrides?[channel] ?? inheritedTransition(for: channel, in: item, asset: asset)
    }
}

enum TransitionChannel: String, Codable, CaseIterable, Identifiable {
    case slide, media
    var id: Self { self }
}

struct CueTransitionOverrides: Codable, Equatable {
    var slide: TransitionSpec?
    var media: TransitionSpec?

    subscript(channel: TransitionChannel) -> TransitionSpec? {
        get { channel == .slide ? slide : media }
        set {
            switch channel {
            case .slide: slide = newValue
            case .media: media = newValue
            }
        }
    }

    var nonempty: Self? { slide == nil && media == nil ? nil : self }

    func validate() throws {
        try slide?.validate()
        try media?.validate()
    }
}
