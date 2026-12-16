import Foundation

/// Start stream, from working out where the stream goes to sending it: the stream keys that are saved, and for the
/// services Screens is signed in to, the broadcast, title, server and key it gets from each one.
@MainActor
enum StreamStart {
    /// The sheet is worth opening: a service will be told a title, or a key is missing.
    static var needsSheet: Bool {
        let destinations = StreamDestinations.shared
        return !destinations.needingKey.isEmpty || (BroadcastCoordinator.shared.settings.asksForDetails && destinations.chosen.contains(where: \.signedIn))
    }

    static func start(setupID: String?, broadcastID: String?, in store: StudioStore) async throws -> JSONRecord {
        let coordinator = BroadcastCoordinator.shared, youTube = YouTubeLive.shared, destinations = StreamDestinations.shared
        guard !coordinator.streaming, !coordinator.configuring, youTube.phase == .idle else { throw StudioError("A stream is already starting or running.") }
        var targets = try destinations.keyTargets()
        if let setupID { try youTube.use(setupID, in: store) }
        let onYouTube = destinations.chosen.first { $0.signedIn && $0.service.signIn == .youTube }
        if broadcastID != nil, onYouTube == nil { throw StudioError("Turn on YouTube to stream to one of its broadcasts.") }
        let title = youTube.details.filled().title
        // Twitch is asked first, because nothing has to be undone there if YouTube then says no.
        if let twitch = destinations.chosen.first(where: { $0.signedIn && $0.service.signIn == .twitch }) {
            targets.append(try await TwitchAccount.shared.target(for: twitch))
        }
        var prepared: YouTubeLive.Prepared?
        if let onYouTube {
            // A setup asked for by name means a new broadcast, and in the sheet a person has already chosen.
            let next = try await youTube.prepare(broadcastID: broadcastID, findingDue: setupID == nil && youTube.sheet != .start)
            prepared = next
            targets.append(.init(destinationID: onYouTube.id, server: next.ingest.server, key: next.ingest.key, maxKbps: nil))
        }
        do {
            let result = try await coordinator.startStream(to: targets)
            if let prepared { youTube.began(prepared) } else { youTube.startedElsewhere() }
            // The title isn't worth holding up the stream for.
            if destinations.chosen.contains(where: { $0.signedIn && $0.service.signIn == .twitch }) {
                let words = prepared?.broadcast.title ?? title
                Task { try? await TwitchAccount.shared.setTitle(words) }
            }
            return result
        } catch {
            if let prepared { youTube.abandon(prepared) }
            throw error
        }
    }
}
