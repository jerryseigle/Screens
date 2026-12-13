import Combine
import CoreGraphics
import Foundation

/// The cameras of the Mac being run, as one small live picture that comes straight from it. It starts with Live
/// Preview in the Video tab and stops when nobody is looking. Screens Cloud only helps the two Macs find each other,
/// which costs nothing. Where a network blocks that, Cloudflare can carry the picture with the paid add-on.
@MainActor
final class OtherMacVideo: ObservableObject {
    static let shared = OtherMacVideo()

    enum State: String, CaseIterable { case off, connecting, on, stopped }

    @Published private(set) var state = State.off
    /// Why there is no picture, in words for the Video tab.
    @Published private(set) var notice: String?
    /// The network blocks it and the add-on would help.
    @Published private(set) var offersAddOn = false

    #if os(macOS)
    private var link: LiveVideoLink?
    #endif
    private var session = ""
    private var carried = ""
    private var picture: CGImage?
    private var layout: (inputs: [String], enlarged: String?) = ([], nil)
    private var asked: String?
    private var ticker: Timer?
    private var work: [Task<Void, Never>] = []
    private var observation: AnyCancellable?
    private var workspace: ShowWorkspace { .shared }

    func start() {
        observation = workspace.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }
    }

    /// The newest picture of an input there, or nil until one arrives.
    func frame(for inputID: String) -> CGImage? {
        guard state == .on, let picture else { return nil }
        return LiveVideoGrid.cut(inputID, from: picture, inputs: layout.inputs, enlarged: layout.enlarged)
    }

    /// Someone here is looking: the Video tab is open, or a display there shows a camera.
    private var wanted: Bool {
        guard let report = OtherMac.shared.report, OtherMac.shared.connection == .running, report.sharesVideo, !report.videoInputs.isEmpty,
              workspace.videoLivePreview else { return false }
        return workspace.drawerOpen && workspace.tab == .video || report.show.outputs.contains { $0.channels?.video != nil }
    }

    /// Starts or stops to match what the operator is looking at.
    func refresh() {
        // After a problem it waits for Live Preview to be turned off and on again, rather than trying for ever.
        if !workspace.videoLivePreview, state == .stopped { state = .off; notice = nil; offersAddOn = false }
        if wanted {
            if state == .off { connect() }
            else if state == .on || state == .connecting, asked != workspace.enlargedVideoInput {
                asked = workspace.enlargedVideoInput
                send(["do": "enlarge", "enlarged": asked ?? ""])
            }
        } else if state == .on || state == .connecting {
            stop()
        }
    }

    func stop() {
        if !session.isEmpty {
            send(["do": "stop"])
            let ended = session
            Task { _ = try? await CloudAccount.shared.call("DELETE", "live-video/\(ended)") }
        }
        end()
        state = .off
        notice = nil
        offersAddOn = false
    }

    private func end() {
        session = ""
        picture = nil
        ticker?.invalidate()
        ticker = nil
        work.forEach { $0.cancel() }
        work = []
        #if os(macOS)
        link?.close()
        link = nil
        #endif
    }

    private func send(_ fields: JSONRecord) {
        OtherMac.shared.send(fields.merging(["kind": "video", "session": session]) { $1 })
    }

    private func connect() {
        #if os(macOS)
        let session = UUID().uuidString
        self.session = session
        state = .connecting
        notice = nil
        offersAddOn = false
        asked = workspace.enlargedVideoInput
        work.append(Task { [weak self] in
            let answer = try? await CloudAccount.shared.call("POST", "live-video", body: ["session": session]) as? JSONRecord
            guard let self, self.session == session else { return }
            let servers = answer?["ice_servers"] as? [JSONRecord] ?? []
            carried = answer?["carried"] as? String ?? "unavailable"
            let link = LiveVideoLink()
            self.link = link
            link.on = { [weak self] event in
                guard let self, self.session == session else { return }
                switch event {
                case .signal(let signal): send(["do": "signal", "signal": signal])
                case .state(let state): change(to: state)
                case .picture(let image):
                    if picture == nil { objectWillChange.send() }
                    picture = image
                }
            }
            link.prepare(servers: servers)
            // The other Mac asks for its own pass, because either network may be the one that blocks video.
            send(["do": "start", "enlarged": asked ?? ""])
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, self.session == session, state == .connecting { blocked() }
        })
        let timer = Timer(timeInterval: 1 / LiveVideoGrid.picturesPerSecond, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.link?.requestPicture() } }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        #endif
    }

    private func change(to name: String) {
        switch name {
        case "connected":
            guard state != .on else { return }
            state = .on
            count()
        case "failed": blocked()
        default: break
        }
    }

    /// Checks in every minute. Screens Cloud counts the time only while Cloudflare carries the video.
    private func count() {
        #if os(macOS)
        let session = session
        work.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.session == session, let link else { return }
                let carried = await link.isCarried()
                let answer = try? await CloudAccount.shared.call("POST", "live-video/beat", body: ["session": session, "carried": carried]) as? JSONRecord
                guard !Task.isCancelled, self.session == session else { return }
                if answer?["keep"] as? Bool == false { self.carried = "used_up"; return blocked() }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        })
        #endif
    }

    private func blocked() {
        send(["do": "stop"])
        let ended = session
        Task { _ = try? await CloudAccount.shared.call("DELETE", "live-video/\(ended)") }
        end()
        state = .stopped
        switch carried {
        case "not_paid":
            notice = "A network between the two Macs blocks live video. Everything else still works. An add-on lets video through."
            offersAddOn = true
        case "used_up": notice = "This month's hours of live video through a blocked network are used up. Everything else still works."
        case "ready": notice = "Live video couldn't connect. Turn Live Preview off and on to try again."
        default: notice = "A network between the two Macs blocks live video. Everything else still works. Another network, such as a phone's hotspot, may let it through."
        }
    }

    func take(_ body: JSONRecord) {
        guard body["session"] as? String == session, !session.isEmpty else { return }
        switch body["do"] as? String {
        case "signal":
            #if os(macOS)
            if let signal = body["signal"] as? JSONRecord { link?.take(signal) }
            #endif
        case "layout":
            let enlarged = body["enlarged"] as? String ?? ""
            layout = (body["inputs"] as? [String] ?? [], enlarged.isEmpty ? nil : enlarged)
        case "stopped":
            end()
            state = .stopped
            notice = body["reason"] as? String
        default: break
        }
    }
}

/// Sends this Mac's cameras to the people running it, while Show them live video is on. The picture is small and
/// gives way when the internet is slow, so it never competes with the stream.
@MainActor
final class VideoToVisitors {
    static let shared = VideoToVisitors()

    #if os(macOS)
    private struct Sending {
        let session: String
        let link: LiveVideoLink
        var enlarged: String?
        var told: [String]?
    }
    private var sending: [String: Sending] = [:]
    private var timer: Timer?
    #endif
    private static let mostInputs = 16

    /// Takes a visitor's message about video. Returns whether they are watching now, or nil when that didn't change.
    func take(_ body: JSONRecord, from id: String) -> Bool? {
        #if os(macOS)
        let session = body["session"] as? String ?? ""
        let enlarged = (body["enlarged"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        switch body["do"] as? String {
        case "start":
            stop(id)
            guard CloudAccount.shared.settings.remoteVideo else {
                send(["do": "stopped", "session": session, "reason": "\(CloudAccount.shared.settings.computerName) isn't showing live video. Someone there can turn it on in Settings › Remote Control."], to: id)
                return false
            }
            let link = LiveVideoLink()
            link.on = { [weak self] event in
                guard let self, sending[id]?.session == session else { return }
                switch event {
                case .signal(let signal): send(["do": "signal", "session": session, "signal": signal], to: id)
                case .state(let state): if state == "failed" || state == "closed" { stop(id) }
                case .picture: break
                }
            }
            sending[id] = Sending(session: session, link: link, enlarged: enlarged)
            Task {
                let answer = try? await CloudAccount.shared.call("POST", "live-video", body: ["session": session]) as? JSONRecord
                guard sending[id]?.session == session else { return }
                // Half as much while this Mac streams, which matters more.
                link.offer(servers: answer?["ice_servers"] as? [JSONRecord] ?? [], size: LiveVideoGrid.size, kbps: BroadcastCoordinator.shared.streaming ? 600 : 1200)
            }
            run()
            return true
        case "signal":
            if let sending = sending[id], sending.session == session, let signal = body["signal"] as? JSONRecord { sending.link.take(signal) }
            return nil
        case "enlarge":
            if sending[id]?.session == session {
                sending[id]?.enlarged = enlarged
                sending[id]?.told = nil
            }
            return nil
        case "stop":
            guard sending[id]?.session == session else { return nil }
            stop(id)
            return false
        default: return nil
        }
        #else
        return nil
        #endif
    }

    func stop(_ id: String) {
        #if os(macOS)
        sending.removeValue(forKey: id)?.link.close()
        if sending.isEmpty { timer?.invalidate(); timer = nil }
        #endif
    }

    /// Someone here turned live video off.
    func stopAll() {
        #if os(macOS)
        for (id, one) in sending {
            send(["do": "stopped", "session": one.session, "reason": "Someone at \(CloudAccount.shared.settings.computerName) turned live video off."], to: id)
            stop(id)
        }
        #endif
    }

    private func send(_ fields: JSONRecord, to id: String) { WorkspaceSync.shared.send(fields.merging(["kind": "video"]) { $1 }, to: id) }

    #if os(macOS)
    private func run() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1 / LiveVideoGrid.picturesPerSecond, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func draw() {
        guard let store = ScreensSessionAccess.store else { return }
        let inputs = Array(store.showSetup.inputs.videoInputs.prefix(Self.mostInputs)), ids = inputs.map(\.id)
        // People looking at the same thing share one picture.
        var drawn: [String: Data] = [:]
        for (id, one) in sending {
            if one.told != ids {
                send(["do": "layout", "session": one.session, "inputs": ids, "enlarged": one.enlarged ?? ""], to: id)
                sending[id]?.told = ids
            }
            let key = one.enlarged ?? ""
            if drawn[key] == nil { drawn[key] = LiveVideoGrid.picture(of: inputs, enlarged: one.enlarged) }
            if let picture = drawn[key] { one.link.send(picture) }
        }
    }
    #endif
}
