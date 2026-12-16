import AVFoundation
import Foundation

/// One place the stream is going: its own connection, which reconnects by itself without touching the others.
@MainActor
final class StreamConnection {
    /// Where the picture is sent for one destination. The key is a secret and stays in memory.
    struct Target: Equatable {
        var destinationID: String
        var server: String
        var key: String
        var maxKbps: Int?
    }

    struct Options {
        var size: FeedSize
        var fps: Int
        var kbps: Int
        var reconnect: Bool
    }

    let target: Target
    private(set) var state = BroadcastState.connecting
    private(set) var kbps = 0
    private(set) var fps = 0
    private(set) var attempts = 0
    private(set) var issue = ""
    private let options: Options
    /// Frames the picture has missed so far, which makes a connection that is otherwise fine a warning.
    private let missedFrames: () -> Int
    private let changed: () -> Void
    private var publisher: RTMPPublisher?
    private var task: Task<Void, Never>?
    private var closed = false

    init(_ target: Target, _ options: Options, missedFrames: @escaping () -> Int, changed: @escaping () -> Void) {
        self.target = target
        self.options = options
        self.missedFrames = missedFrames
        self.changed = changed
        task = Task { [weak self] in await self?.run() }
    }

    var isSending: Bool { state == .onAir || state == .warning }

    func close() {
        closed = true
        task?.cancel()
        let old = publisher
        publisher = nil
        Task { await old?.close() }
    }

    func video(_ sample: CMSampleBuffer) async { await publisher?.video(sample) }
    func audio(_ sample: CMSampleBuffer) async { await publisher?.audio(sample) }

    private func set(_ next: BroadcastState) {
        guard !closed else { return }
        state = next
        changed()
    }

    private func run() async {
        var failures = 0
        while !closed {
            let next = RTMPPublisher()
            set(failures > 0 ? .retrying : .connecting)
            do {
                try await next.connect(server: target.server, key: target.key, size: options.size, fps: options.fps,
                                       rate: min(options.kbps, target.maxKbps ?? options.kbps) * 1000)
                guard !closed else { await next.close(); return }
                publisher = next
                var low = 0
                var lastMissed = missedFrames()
                while !closed {
                    try await Task.sleep(for: .seconds(1))
                    let seen = await next.statistics()
                    guard !closed else { break }
                    guard seen.connected else { throw StudioError("The streaming connection was interrupted.") }
                    kbps = seen.bytesPerSecond * 8 / 1000
                    fps = seen.fps
                    let delivering = seen.fps > 0 && seen.bytesPerSecond > 0
                    low = delivering ? 0 : low + 1
                    if low >= 10 { throw StudioError("The encoder stopped delivering frames.") }
                    if delivering {
                        failures = 0
                        issue = ""
                    }
                    let slow = delivering && seen.fps < options.fps * 7 / 10
                    let missed = missedFrames()
                    set(low > 2 || slow || missed - lastMissed > options.fps / 5 ? .warning : (delivering ? .onAir : .connecting))
                    lastMissed = missed
                }
            } catch {
                // The transport's own words can include the address with its key, so they never reach the screen or a command.
                if !closed { issue = "No signal is getting through. Check the server address, the stream key and the internet." }
            }
            publisher = nil
            kbps = 0
            fps = 0
            await next.close()
            guard !closed else { return }
            guard options.reconnect else { set(.failed); return }
            failures += 1
            attempts += 1
            set(.retrying)
            try? await Task.sleep(for: .seconds(min(30, 1 << min(failures - 1, 5))))
        }
    }
}
