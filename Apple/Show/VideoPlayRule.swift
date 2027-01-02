import Foundation

/// When a video from the media library plays its own sound.
enum VideoSoundChoice: String, Codable, CaseIterable {
    /// Plays when the video is by itself, like a movie or a testimony, and stays off while it is behind words.
    case automatic
    /// Always plays, behind words too.
    case on
    case off

    var title: String {
        switch self {
        case .automatic: return "On when it plays by itself"
        case .on: return "Always on"
        case .off: return "Off"
        }
    }
}

/// What a video from the media library does when it reaches its end.
enum VideoEndingChoice: String, Codable, CaseIterable {
    /// Stops when the video is by itself, like a movie, and loops while it is behind words.
    case automatic
    case loop
    /// Stops on the last frame.
    case hold
    /// Clears the Media layer.
    case clear
}

/// Decides which videos on the displays are playing by themselves and which are behind words, which settles whether each
/// is heard and whether it loops. Every display, the stream
/// and the previews share one player for a video, so they share one answer.
///
/// A video that has been behind words stays quiet until it is played again. Otherwise clearing the words for a moment
/// during a song would start the background's sound and turn the mixer down in the middle of worship.
struct VideoPlayRule {
    /// Each take that has been on a display, and whether it has been behind words.
    private var behindWords: [String: Bool] = [:]

    mutating func follow(_ outputs: [StudioOutput]) {
        var live: [String: Bool] = [:]
        for output in outputs {
            for (take, behind) in output.videosByTake { live[take] = behind || live[take] == true }
        }
        // A video that is fading out keeps its answer, so a few that have left the displays are remembered.
        if behindWords.count > 60 { behindWords = behindWords.filter { live[$0.key] != nil } }
        for (take, behind) in live { behindWords[take] = behind || behindWords[take] == true }
    }

    /// The video is on a display and has no words over it. A preview that was never on a display isn't heard.
    func playsByItself(_ takeID: String?) -> Bool { takeID.flatMap { behindWords[$0] } == false }
}

extension StudioOutput {
    /// The videos this display draws as media, by take, and whether each is behind words. A stage screen's layout is for
    /// the band and speaker, so its words never count.
    fileprivate var videosByTake: [String: Bool] {
        let look = displayLook
        guard look.stageLayoutID == nil else { return [:] }
        let announcement = look.visibleLayers.contains(.announcement) ? channels?.announcement : nil
        let announcementWords = announcement?.showsWords == true
        var result: [String: Bool] = [:]
        if let announcement, announcement.backgroundMedia?.isMovie == true { result[announcement.takeID] = announcementWords }
        let songWordsOnly = look.wordsOnlyForSongs && live?.itemKind == .song && live?.backgroundOnly == false
        // The church logo is a background too: it stays up, looping quietly, until it is cleared.
        if look.visibleLayers.contains(.media), !songWordsOnly, let media = channels?.media, media.backgroundMedia?.isMovie == true {
            let words = look.visibleLayers.contains(.slide) && visibleForeground?.showsWords == true
            // A song's own video is its background even on a slide with no words, such as an instrumental.
            result[media.takeID] = words || announcementWords || media.itemKind == .song || media.itemID == LiveCue.logoItemID
        }
        return result
    }
}

extension LiveCue {
    static let logoItemID = "logo"

    /// The slide has words on screen now.
    fileprivate var showsWords: Bool {
        slide.showsWords(except: Set((slide.builds ?? []).dropFirst(buildStep ?? 0).flatMap(\.objectIDs)))
    }
}

extension ServiceItem {
    /// The video of a slide that plays by itself, like a movie, so whether it loops is a choice. Behind words, and in a
    /// song, a video always loops.
    func movie(on slide: StudioSlide, media: MediaAsset?) -> MediaAsset? {
        guard let media, media.isMovie, kind != .song, !slide.showsWords() else { return nil }
        return media
    }
}

extension StudioSlide {
    /// The slide has words, leaving out objects that haven't appeared yet. A clock or a countdown isn't words, so a
    /// countdown video keeps its sound.
    func showsWords(except waiting: Set<String> = []) -> Bool {
        objects.contains { object in
            guard object.elementKind == .text, object.hidden != true, (object.opacity ?? 1) > 0, !waiting.contains(object.id) else { return false }
            let link = object.style?.text("linked_text").flatMap(LinkedText.init(rawValue:))
            if let link, [.time, .timeSeconds, .time24, .date, .dateLong, .weekday, .timecode, .timer].contains(link) { return false }
            return link?.isLive == true || object.text.contains { !$0.isWhitespace }
        }
    }
}
