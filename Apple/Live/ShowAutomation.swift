import Foundation
import Combine

/// Runs what happens with nobody pressing a button: macro steps, the actions a slide runs when it goes live,
/// timer cues, overlays that take themselves down, and the Coming up list that tells the operator about them.
@MainActor
final class ShowAutomation: ObservableObject {
    static let shared = ShowAutomation()

    struct ActivityEntry: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let source: String
        let text: String
        let ok: Bool
        var record: JSONRecord {
            ["date": ISO8601DateFormatter().string(from: date), "source": source, "text": text, "ok": ok]
        }
    }

    struct RunningMacro: Identifiable, Equatable {
        let id: UUID
        let macroID: String?
        let name: String
        var step: Int
        var stepCount: Int
        var waitingUntil: Date?
    }

    /// Something that will happen on its own, for the Coming up strip.
    struct Upcoming: Identifiable, Equatable {
        enum Certainty: String { case running, clock, armed, following }
        let id: String
        let date: Date?
        let title: String
        let detail: String
        let symbol: String
        let certainty: Certainty
        /// The command that cancels it, if there is one.
        var cancel: (name: String, args: [String: String])?

        static func == (lhs: Upcoming, rhs: Upcoming) -> Bool {
            lhs.id == rhs.id && lhs.date == rhs.date && lhs.title == rhs.title && lhs.detail == rhs.detail
        }

        var record: JSONRecord {
            var result: JSONRecord = ["id": id, "title": title, "detail": detail, "certainty": certainty.rawValue]
            if let date {
                result["at"] = ISO8601DateFormatter().string(from: date)
                result["seconds_from_now"] = (date.timeIntervalSinceNow * 10).rounded() / 10
            }
            if let cancel { result["cancel_command"] = cancel.name; result["cancel_arguments"] = cancel.args }
            return result
        }
    }

    @Published private(set) var activity: [ActivityEntry] = []
    @Published private(set) var running: [RunningMacro] = []
    @Published private(set) var upcoming: [Upcoming] = []
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var seenTakes: [String] = []
    private var seenTakeSet = Set<String>()
    private var firedCues = Set<String>()
    /// The value each timer run started from, so a cue it started past does not fire.
    private var runStarts: [String: Double] = [:]
    private var observation: AnyCancellable?
    private var ticker: Timer?
    private weak var store: StudioStore?

    func register(in store: StudioStore) {
        self.store = store
        ScreensSessionAccess.store = store
        observation = store.sessionChanges.receive(on: RunLoop.main).sink { [weak self] session in self?.observe(session) }
        ticker?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer

        let wait = CommandField("wait", "boolean", "Return only after every step has run. By default the steps start and the command returns at once.", required: false)
        let runResult = CommandField.structure([
            CommandField("run_id", "string", "ID of this run, for stop_macros."),
            CommandField("steps", "integer", "Steps run, when wait is true.", required: false),
            CommandField("errors", "array", "Steps that failed, when wait is true.", required: false, items: ["type": "string"])
        ])
        store.registerNativeAsyncTool(name: "run_macro", description: "Run a macro's steps in order, as pressing its button does. A macro marked as a moment becomes the lit moment of the service.",
                                      inputs: CommandField.structure([ShowCommands.macroID, wait]), outputSchema: runResult) { [self] args in
            guard let store = self.store, let macro = store.showSetup.macros.first(where: { $0.id == args["macro_id"] as? String }) else {
                throw StudioError("Choose a macro from list_macros.")
            }
            return try await start(macro.actions, name: macro.name, macroID: macro.id, source: store.commandSource, wait: args["wait"] as? Bool == true)
        }
        store.registerNativeAsyncTool(name: "run_actions", description: "Run a list of steps once without saving them as a macro. Any command can be a step, and wait pauses.",
                                      inputs: CommandField.structure([CommandField("actions", "array", "Steps in order.", items: ShowAction.schema), wait]),
                                      outputSchema: runResult) { [self] args in
            let steps = try ShowCommands.actions(args["actions"])
            return try await start(steps, name: "Steps", macroID: nil, source: self.store?.commandSource ?? "operator", wait: args["wait"] as? Bool == true)
        }
        store.registerNativeTool(name: "stop_macros", description: "Stop running macros before their remaining steps run. Steps already run are not taken back.",
                                 inputs: CommandField.structure([CommandField("run_id", "string", "Stop only this run. Omit to stop every running macro.", required: false)]),
                                 outputSchema: PresentationCommands.ack) { [self] args in
            if let id = (args["run_id"] as? String).flatMap(UUID.init(uuidString:)) { stop(id) } else { tasks.keys.forEach(stop) }
            return ["ok": true]
        }
        store.registerNativeTool(name: "list_running_macros", description: "List macros running now, the step each is on and when a wait ends.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("running", "array", "Running macros.", items: ["type": "object"])]),
                                 readOnly: true) { [self] _ in
            ["running": running.map { run in
                var record: JSONRecord = ["run_id": run.id.uuidString, "name": run.name, "step": run.step + 1, "step_count": run.stepCount]
                record["macro_id"] = run.macroID
                if let until = run.waitingUntil { record["waiting_seconds"] = max(0, until.timeIntervalSinceNow) }
                return record
            }]
        }
        store.registerNativeTool(name: "list_action_types", description: "List the common steps a macro, slide action, timer cue or control mapping can run, with each command's inputs. Any other command can also be a step.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("types", "array", "Step types by category.", items: ["type": "object"])]),
                                 readOnly: true) { [weak store] _ in
            let tools = Dictionary((store?.tools ?? []).compactMap { tool in (tool["name"] as? String).map { ($0, tool) } }, uniquingKeysWith: { a, _ in a })
            return ["types": ActionCatalog.entries.map { entry in
                var record: JSONRecord = ["command": entry.command, "title": entry.title, "category": entry.category, "symbol": entry.symbol]
                if entry.command == ShowAction.wait {
                    record["inputs"] = CommandField.structure([CommandField("seconds", "number", "Seconds to pause.", min: 0, max: 3600)])
                } else {
                    record["inputs"] = tools[entry.command]?["inputSchema"]
                    record["available"] = tools[entry.command] != nil
                }
                return record
            }]
        }
        store.registerNativeTool(name: "get_activity_log", description: "Read what automation did and when: macro steps, slide actions, timer cues and commands from MIDI, the network and other apps, newest first, with any that failed.",
                                 inputs: CommandField.structure([CommandField("limit", "integer", "How many entries. Defaults to 50.", required: false, min: 1, max: 500)]),
                                 outputSchema: CommandField.structure([CommandField("entries", "array", "Activity, newest first.", items: ["type": "object"])]), readOnly: true) { [self] args in
            ["entries": activity.prefix((args["limit"] as? NSNumber)?.intValue ?? 50).map(\.record)]
        }
        store.registerNativeTool(name: "clear_activity_log", description: "Empty the activity log.", inputs: CommandField.structure([]), outputSchema: PresentationCommands.ack) { [self] _ in
            activity.removeAll()
            return ["ok": true]
        }
        store.registerNativeTool(name: "get_coming_up", description: "What will happen with nobody pressing a button, soonest first: running timer cues and timers reaching zero, slides that advance on their own, overlays that take themselves down, macro waits, the next service and anything following another app. Each has the command that cancels it when there is one.",
                                 inputs: CommandField.structure([]), outputSchema: CommandField.structure([CommandField("upcoming", "array", "Events, soonest first.", items: ["type": "object"])]),
                                 readOnly: true) { [self] _ in
            refreshUpcoming()
            return ["upcoming": upcoming.map(\.record)]
        }
    }

    // MARK: Running steps

    private func start(_ steps: [ShowAction], name: String, macroID: String?, source: String, wait: Bool) async throws -> JSONRecord {
        let id = UUID()
        if let macroID, let macro = store?.showSetup.macros.first(where: { $0.id == macroID }), macro.isMoment {
            store?.updateLive { $0.live.momentMacroID = macroID }
        }
        running.append(RunningMacro(id: id, macroID: macroID, name: name, step: 0, stepCount: steps.count))
        log(source, "Run " + name, ok: true)
        if wait {
            let errors = await run(steps, runID: id, source: source, depth: 0)
            finish(id)
            var result: JSONRecord = ["run_id": id.uuidString, "steps": steps.count]
            if !errors.isEmpty { result["errors"] = errors }
            return result
        }
        tasks[id] = Task { [weak self] in
            _ = await self?.run(steps, runID: id, source: source, depth: 0)
            self?.finish(id)
        }
        return ["run_id": id.uuidString]
    }

    /// Runs steps in order. A failed step is logged and the rest still run, as a volunteer would expect.
    @discardableResult
    func run(_ steps: [ShowAction], runID: UUID? = nil, source: String, depth: Int = 0) async -> [String] {
        guard depth < 8, let store else {
            log(source, "Stopped: macros call each other too deeply.", ok: false)
            return ["Macros call each other too deeply."]
        }
        var errors: [String] = []
        for (index, step) in steps.enumerated() {
            if Task.isCancelled { break }
            if let runID, let slot = running.firstIndex(where: { $0.id == runID }) { running[slot].step = index }
            if let seconds = step.waitSeconds {
                if let runID, let slot = running.firstIndex(where: { $0.id == runID }) { running[slot].waitingUntil = Date().addingTimeInterval(seconds) }
                try? await Task.sleep(for: .seconds(seconds))
                if let runID, let slot = running.firstIndex(where: { $0.id == runID }) { running[slot].waitingUntil = nil }
                continue
            }
            let words = ActionCatalog.sentence(step, store: store)
            do {
                if step.command == "run_macro", case .string(let id)? = step.arguments["macro_id"],
                   let macro = store.showSetup.macros.first(where: { $0.id == id }) {
                    if macro.isMoment { store.updateLive { $0.live.momentMacroID = id } }
                    errors += await run(macro.actions, runID: runID, source: source, depth: depth + 1)
                    continue
                }
                guard store.hasCommand(step.command) else { throw StudioError("Screens has no command named \(step.command).") }
                _ = try await ThisMac.$only.withValue(true) { try await store.performAsync(step.command, step.argumentRecord, source: source) }
                log(source, words, ok: true)
            } catch {
                errors.append(words + ": " + error.localizedDescription)
                log(source, words + " failed: " + error.localizedDescription, ok: false)
            }
        }
        return errors
    }

    private func finish(_ id: UUID) {
        tasks[id] = nil
        running.removeAll { $0.id == id }
    }

    private func stop(_ id: UUID) {
        tasks[id]?.cancel()
        finish(id)
    }

    func log(_ source: String, _ text: String, ok: Bool) {
        activity.insert(ActivityEntry(date: Date(), source: source, text: text, ok: ok), at: 0)
        if activity.count > 500 { activity.removeLast(activity.count - 500) }
    }

    // MARK: Slide actions

    private func observe(_ session: StudioSession) {
        var fresh: [(takeID: String, cue: LiveCue)] = []
        for output in session.outputs {
            for cue in [output.live, output.channels?.announcement].compactMap({ $0 }) where !cue.backgroundOnly {
                if seenTakeSet.insert(cue.takeID).inserted {
                    seenTakes.append(cue.takeID)
                    fresh.append((cue.takeID, cue))
                }
            }
        }
        if seenTakes.count > 400 {
            for old in seenTakes.prefix(200) { seenTakeSet.remove(old) }
            seenTakes.removeFirst(200)
        }
        for (_, cue) in fresh {
            guard let steps = cue.slide.actions, !steps.isEmpty else { continue }
            let id = UUID()
            running.append(RunningMacro(id: id, macroID: nil, name: "Slide " + cue.slide.label, step: 0, stepCount: steps.count))
            tasks[id] = Task { [weak self] in
                _ = await self?.run(steps, runID: id, source: "slide " + cue.slide.label)
                self?.finish(id)
            }
        }
        refreshUpcoming()
    }

    // MARK: Timers and self-clearing overlays

    private func tick() {
        guard let store else { return }
        let now = Date()
        let setup = store.showSetup
        let live = store.ownShowLive
        for timer in setup.timers {
            guard let run = live.timers[timer.id], run.running else { continue }
            let value = TimerClock.value(timer, run: run, setup: setup, at: now)
            let key = timer.id + run.runID
            if runStarts[key] == nil { runStarts[key] = value }
            let startedFrom = runStarts[key] ?? value
            for cue in timer.cues {
                let fireKey = run.runID + cue.id
                guard !firedCues.contains(fireKey) else { continue }
                let reached = timer.kind.countsDown ? (value <= cue.at && startedFrom > cue.at) : (value >= cue.at && startedFrom < cue.at)
                if reached {
                    firedCues.insert(fireKey)
                    Task { await self.run(cue.actions, source: "timer " + timer.name) }
                }
            }
            // A countdown that stops at zero, or an elapsed timer that reached its length, stops running.
            if !timer.overrun {
                let done = timer.kind.countsDown ? value <= 0 : (timer.duration > 0 && value >= timer.duration)
                if done { ThisMac.$only.withValue(true) { _ = try? store.perform("stop_timer", ["timer_id": timer.id]) } }
            }
        }
        // Overlays with a clearing time take themselves down.
        for output in store.session.outputs {
            for shown in output.channels?.overlays ?? [] {
                guard let seconds = shown.autoClearSeconds, now.timeIntervalSince(shown.shownAt) >= seconds else { continue }
                ThisMac.$only.withValue(true) { _ = try? store.perform("hide_overlay", ["overlay_id": shown.overlayID, "output_id": output.id]) }
            }
        }
        refreshUpcoming(now: now)
    }

    func refreshUpcoming(now: Date = Date()) {
        guard let store else { return }
        let setup = store.showSetup
        let live = store.ownShowLive
        var events: [Upcoming] = []
        for timer in setup.timers {
            guard let run = live.timers[timer.id], run.running else { continue }
            let value = TimerClock.value(timer, run: run, setup: setup, at: now)
            for cue in timer.cues where !firedCues.contains(run.runID + cue.id) {
                let seconds = timer.kind.countsDown ? value - cue.at : cue.at - value
                guard seconds >= 0 else { continue }
                let steps = cue.actions.map { ActionCatalog.sentence($0, setup: setup, store: store) }.joined(separator: ", ")
                events.append(Upcoming(id: "cue-" + cue.id, date: now.addingTimeInterval(seconds),
                                       title: timer.name + " at " + TimerClock.text(cue.at, format: timer.format),
                                       detail: steps.isEmpty ? "No steps" : steps, symbol: "timer", certainty: .running,
                                       cancel: ("stop_timer", ["timer_id": timer.id])))
            }
            if let end = TimerClock.finishes(timer, run: run, setup: setup, at: now) {
                events.append(Upcoming(id: "end-" + timer.id, date: end, title: timer.name + " ends",
                                       detail: timer.kind == .elapsed ? "Stops counting" : "Reaches 0:00", symbol: timer.kind.symbol,
                                       certainty: .running, cancel: ("stop_timer", ["timer_id": timer.id])))
            }
        }
        for advance in store.ownSlideAdvanceDeadlines {
            let label = store.session.service.items.flatMap(\.slides).first { $0.id == advance.slideID }?.label ?? "next slide"
            let names = advance.outputIDs.compactMap { id in store.ownOutputs.first { $0.id == id }?.name }.joined(separator: ", ")
            events.append(Upcoming(id: "advance-" + advance.slideID + names, date: advance.date, title: "Advances to " + label,
                                   detail: names, symbol: "forward.end", certainty: .running))
        }
        for output in store.session.outputs {
            for shown in output.channels?.overlays ?? [] {
                guard let seconds = shown.autoClearSeconds else { continue }
                events.append(Upcoming(id: "overlay-" + output.id + shown.overlayID, date: shown.shownAt.addingTimeInterval(seconds),
                                       title: shown.name + " clears", detail: output.name, symbol: "square.2.layers.3d", certainty: .running,
                                       cancel: ("hide_overlay", ["overlay_id": shown.overlayID, "output_id": output.id])))
            }
        }
        for run in running {
            if let until = run.waitingUntil {
                events.append(Upcoming(id: "macro-" + run.id.uuidString, date: until, title: run.name + " continues",
                                       detail: "Step \(run.step + 2) of \(run.stepCount)", symbol: "bolt", certainty: .running,
                                       cancel: ("stop_macros", ["run_id": run.id.uuidString])))
            }
        }
        if let next = TimerClock.nextService(setup: setup, at: now), next.start > now {
            events.append(Upcoming(id: "service-" + next.time.id, date: next.start, title: next.time.name + " starts",
                                   detail: "Service time", symbol: "calendar", certainty: .clock))
        }
        events += BandFollowing.upcomingEvents()
        events.sort { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        if events != upcoming { upcoming = events }
    }
}
