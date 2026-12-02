import Foundation

/// A countdown, a countdown to a time of day, a countdown to the next service, or an elapsed timer.
/// Any text box can show a timer, and a timer can run actions at moments it passes, such as putting up a
/// slide with one minute left.
struct ShowTimer: Identifiable, Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case countdown
        case countdownToTime = "countdown_to_time"
        case nextService = "next_service"
        case elapsed

        var title: String {
            switch self {
            case .countdown: "Countdown"
            case .countdownToTime: "Countdown to a time"
            case .nextService: "Countdown to next service"
            case .elapsed: "Elapsed"
            }
        }
        var symbol: String {
            switch self {
            case .countdown: "timer"
            case .countdownToTime: "clock.badge"
            case .nextService: "calendar.badge.clock"
            case .elapsed: "stopwatch"
            }
        }
        /// Kinds that count toward a moment on the clock rather than a length of time.
        var followsClock: Bool { self == .countdownToTime || self == .nextService }
        var countsDown: Bool { self != .elapsed }
    }

    enum Format: String, Codable, CaseIterable {
        /// Minutes and seconds, with hours added when needed.
        case automatic
        case hoursMinutesSeconds = "h_mm_ss"
        case minutesSeconds = "mm_ss"
        case seconds
    }

    var id = UUID().uuidString
    var name: String
    var kind = Kind.countdown
    /// Seconds a countdown runs, or the length at which an elapsed timer stops.
    var duration = 300.0
    /// For a countdown to a time: the time of day, written 24-hour as "HH:mm".
    var targetTime: String?
    /// Keep counting past zero (shown with a minus sign) instead of stopping at 0:00.
    var overrun = false
    var format = Format.automatic
    /// Actions that run once each time the timer passes a moment.
    var cues: [TimerCue] = []

    func validate() throws {
        try StudioValidation.name(name, "Timer name")
        guard (0...86_400).contains(duration) else { throw StudioError("A timer can run up to 24 hours.") }
        if kind == .countdownToTime {
            guard let targetTime, Self.minutes(of: targetTime) != nil else {
                throw StudioError("Give a countdown to a time its time of day, such as 10:30 or 18:00.")
            }
        }
        for cue in cues {
            guard (-86_400...86_400).contains(cue.at) else { throw StudioError("A timer cue must be within 24 hours.") }
            try cue.actions.forEach { try $0.validate() }
        }
    }

    /// Minutes after midnight for "HH:mm".
    static func minutes(of text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }
}

/// When a running timer passes `at` seconds (left, for a countdown; counted, for an elapsed timer) its actions run once.
struct TimerCue: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var at: Double
    var actions: [ShowAction]
    var record: JSONRecord { ["id": id, "at": at, "actions": actions.map(\.record)] }
}

/// When the church meets, so one countdown can always count to the next service.
struct ServiceTime: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    /// 1 is Sunday and 7 is Saturday, as on the Gregorian calendar.
    var weekday: Int
    /// 24-hour "HH:mm".
    var time: String

    func validate() throws {
        try StudioValidation.name(name, "Service time name")
        guard (1...7).contains(weekday), ShowTimer.minutes(of: time) != nil else {
            throw StudioError("Give a service time a weekday from 1 (Sunday) to 7 (Saturday) and a time such as 10:30.")
        }
    }

    var record: JSONRecord { ["id": id, "name": name, "weekday": weekday, "time": time] }

    /// The start of this service at or after `date`.
    func nextStart(after date: Date, calendar: Calendar = .current) -> Date? {
        guard let minutes = ShowTimer.minutes(of: time) else { return nil }
        var parts = DateComponents()
        parts.weekday = weekday
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        parts.second = 0
        return calendar.nextDate(after: date.addingTimeInterval(-1), matching: parts, matchingPolicy: .nextTime)
    }
}

/// A timer's run: when it started and the time it had already counted before the last start.
struct TimerRun: Codable, Equatable {
    var startedAt: Date?
    var banked = 0.0
    /// Changes on every reset, so each cue fires once per run.
    var runID = UUID().uuidString
    /// For timers that follow the clock: the value shown while stopped.
    var frozen: Double?

    var running: Bool { startedAt != nil }
}

enum TimerClock {
    /// Seconds left for a countdown (negative past zero), or seconds counted for an elapsed timer.
    static func value(_ timer: ShowTimer, run: TimerRun?, setup: ShowSetup, at now: Date = Date()) -> Double {
        let run = run ?? TimerRun()
        switch timer.kind {
        case .countdown:
            let left = timer.duration - counted(run, at: now)
            return timer.overrun ? left : max(0, left)
        case .elapsed:
            let counted = counted(run, at: now)
            return timer.overrun || timer.duration <= 0 ? counted : min(counted, timer.duration)
        case .countdownToTime, .nextService:
            if !run.running, let frozen = run.frozen { return frozen }
            guard let target = target(of: timer, setup: setup, at: now) else { return 0 }
            let left = target.timeIntervalSince(now)
            return timer.overrun ? left : max(0, left)
        }
    }

    static func counted(_ run: TimerRun, at now: Date) -> Double {
        run.banked + (run.startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    /// The moment a clock-following timer counts to.
    static func target(of timer: ShowTimer, setup: ShowSetup, at now: Date) -> Date? {
        switch timer.kind {
        case .countdownToTime:
            guard let minutes = timer.targetTime.flatMap(ShowTimer.minutes) else { return nil }
            let calendar = Calendar.current
            let today = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now) ?? now
            // A time already passed today still counts past zero for the grace period, then moves to tomorrow.
            let grace = setup.serviceGraceMinutes * 60
            if today.timeIntervalSince(now) < -grace { return calendar.date(byAdding: .day, value: 1, to: today) }
            return today
        case .nextService:
            return nextService(setup: setup, at: now)?.start
        default:
            return nil
        }
    }

    /// The next service, still counted to for a few minutes after it starts so a late cue runs past zero.
    static func nextService(setup: ShowSetup, at now: Date) -> (time: ServiceTime, start: Date)? {
        let from = now.addingTimeInterval(-setup.serviceGraceMinutes * 60)
        return setup.serviceTimes.compactMap { time in time.nextStart(after: from).map { (time, $0) } }
            .min { $0.1 < $1.1 }
    }

    static func text(_ seconds: Double, format: ShowTimer.Format) -> String {
        let negative = seconds < -0.5
        // Round toward the displayed second, so a countdown reads 1:00 for the whole second before 0:59.
        let whole = Int((abs(seconds)).rounded(negative ? .down : .up))
        let hours = whole / 3600, minutes = (whole % 3600) / 60, secs = whole % 60
        let body: String
        switch format {
        case .seconds: body = String(whole)
        case .minutesSeconds: body = String(format: "%02d:%02d", whole / 60, secs)
        case .hoursMinutesSeconds: body = String(format: "%d:%02d:%02d", hours, minutes, secs)
        case .automatic: body = hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
        }
        return (negative ? "−" : "") + body
    }

    static func display(_ timer: ShowTimer, run: TimerRun?, setup: ShowSetup, at now: Date = Date()) -> String {
        text(value(timer, run: run, setup: setup, at: now), format: timer.format)
    }

    /// When a running countdown reaches zero or an elapsed timer its length, for timers that stop there.
    static func finishes(_ timer: ShowTimer, run: TimerRun, setup: ShowSetup, at now: Date) -> Date? {
        guard run.running, !timer.overrun else { return nil }
        let value = value(timer, run: run, setup: setup, at: now)
        switch timer.kind {
        case .elapsed: return timer.duration > 0 ? now.addingTimeInterval(timer.duration - value) : nil
        default: return now.addingTimeInterval(value)
        }
    }
}

extension StudioSession {
    func timerIndex(_ id: String) throws -> Int { try showSetup.timers.index(of: id, "Timer") }

    func timerRecord(_ timer: ShowTimer, at now: Date = Date()) -> JSONRecord {
        let run = live.timers[timer.id]
        let setup = showSetup
        var record: JSONRecord = [
            "id": timer.id, "name": timer.name, "kind": timer.kind.rawValue, "duration": timer.duration,
            "overrun": timer.overrun, "format": timer.format.rawValue, "running": run?.running ?? false,
            "value_seconds": TimerClock.value(timer, run: run, setup: setup, at: now),
            "display": TimerClock.display(timer, run: run, setup: setup, at: now),
            "cues": timer.cues.map(\.record)
        ]
        record["target_time"] = timer.targetTime
        if timer.kind.followsClock, let target = TimerClock.target(of: timer, setup: setup, at: now) {
            record["counts_to"] = ISO8601DateFormatter().string(from: target)
        }
        if timer.kind == .nextService, let next = TimerClock.nextService(setup: setup, at: now) { record["next_service"] = next.time.name }
        return record
    }

    mutating func startTimer(_ id: String, restart: Bool = false, at now: Date = Date()) throws {
        let timer = showSetup.timers[try timerIndex(id)]
        var run = restart ? TimerRun() : (live.timers[id] ?? TimerRun())
        guard !run.running else { return }
        if !restart, timer.kind == .countdown, TimerClock.value(timer, run: run, setup: showSetup, at: now) <= 0, !timer.overrun {
            run = TimerRun()
        }
        run.startedAt = now
        run.frozen = nil
        live.timers[id] = run
    }

    mutating func stopTimer(_ id: String, at now: Date = Date()) throws {
        let timer = showSetup.timers[try timerIndex(id)]
        guard var run = live.timers[id], run.running else { return }
        if timer.kind.followsClock { run.frozen = TimerClock.value(timer, run: run, setup: showSetup, at: now) }
        run.banked = TimerClock.counted(run, at: now)
        run.startedAt = nil
        live.timers[id] = run
    }
}

extension ShowCommands {
    static let timerID = CommandField("timer_id", "string", "Timer ID from list_timers.")

    static let timerFields: [CommandField] = [
        CommandField("name", "string", "Timer name, as text boxes and the operator see it.", required: false),
        CommandField("kind", "string", "countdown runs for duration_seconds; countdown_to_time counts to target_time today; next_service counts to the next service time; elapsed counts up.", required: false, choices: ShowTimer.Kind.allCases.map(\.rawValue)),
        CommandField("duration_seconds", "number", "Length of a countdown, or where an elapsed timer stops (0 means it never stops).", required: false, min: 0, max: 86_400),
        CommandField("target_time", "string", "For countdown_to_time: 24-hour time of day, such as 10:30 or 18:00.", required: false),
        CommandField("overrun", "boolean", "Keep counting past zero with a minus sign instead of stopping at 0:00.", required: false),
        CommandField("format", "string", "How the time reads: automatic (m:ss, with hours when needed), h_mm_ss, mm_ss or seconds.", required: false, choices: ShowTimer.Format.allCases.map(\.rawValue)),
        CommandField("cues", "array", "Actions run once when a running timer passes a moment. at is seconds left for a countdown or seconds counted for an elapsed timer; 0 is when a countdown ends.", required: false, items: CommandField.structure([
            CommandField("id", "string", "Cue ID. Omit for a new cue.", required: false),
            CommandField("at", "number", "Seconds left (countdowns) or counted (elapsed timers)."),
            CommandField("actions", "array", "Commands to run.", items: ShowAction.schema)
        ]))
    ]

    static let timerRecordSchema = CommandField.structure([
        CommandField("id", "string", "Timer ID."), CommandField("name", "string", "Timer name."),
        CommandField("kind", "string", "Timer kind.", choices: ShowTimer.Kind.allCases.map(\.rawValue)),
        CommandField("duration", "number", "Countdown length or elapsed limit in seconds."),
        CommandField("target_time", "string", "Time of day for countdown_to_time.", required: false),
        CommandField("overrun", "boolean", "Counts past zero."), CommandField("format", "string", "Display format."),
        CommandField("running", "boolean", "The timer is counting."),
        CommandField("value_seconds", "number", "Seconds left (negative past zero) or seconds counted."),
        CommandField("display", "string", "The time as text boxes show it."),
        CommandField("counts_to", "string", "The moment a clock timer counts to, ISO 8601.", required: false),
        CommandField("next_service", "string", "Name of the service a next_service timer counts to.", required: false),
        CommandField("cues", "array", "Actions at moments of the timer.", items: ["type": "object"])
    ])

    static func applyTimer(_ args: CommandValues, to timer: inout ShowTimer) throws {
        if let name = args.optionalString("name") { timer.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let kind = args.optionalString("kind") { timer.kind = ShowTimer.Kind(rawValue: kind) ?? timer.kind }
        if let duration = args.optionalNumber("duration_seconds") { timer.duration = duration }
        if let target = args.optionalString("target_time") { timer.targetTime = target.isEmpty ? nil : target }
        if let overrun = args.optionalFlag("overrun") { timer.overrun = overrun }
        if let format = args.optionalString("format") { timer.format = ShowTimer.Format(rawValue: format) ?? timer.format }
        if let cues = args.raw["cues"] as? [JSONRecord] {
            timer.cues = try cues.map { record in
                guard let at = (record["at"] as? NSNumber)?.doubleValue else { throw StudioError("Give each timer cue its moment in seconds.") }
                return TimerCue(id: record["id"] as? String ?? UUID().uuidString, at: at, actions: try actions(record["actions"]))
            }.sorted { $0.at > $1.at }
        }
        if timer.kind == .countdownToTime, timer.targetTime == nil { timer.targetTime = "10:00" }
    }

    static let timerCommands: [CommandDefinition] = [
        CommandDefinition("list_timers", "List every timer with its kind, settings, whether it is running and the time it shows now.", [],
                          result: CommandField.structure([CommandField("timers", "array", "Timers.", items: timerRecordSchema)]), readOnly: true) { state, _ in
            ["timers": state.session.showSetup.timers.map { state.session.timerRecord($0) }]
        },
        CommandDefinition("get_timer", "Read one timer's settings, state and the time it shows now.", [timerID],
                          result: PresentationCommands.wrap("timer", timerRecordSchema), readOnly: true) { state, args in
            ["timer": state.session.timerRecord(state.session.showSetup.timers[try state.session.timerIndex(args.string("timer_id"))])]
        },
        CommandDefinition("create_timer", "Create a timer. Show it in any text box by setting linked_text to timer and linked_timer_id to its ID, or by typing {timer:Name} in the text.",
                          [CommandField("name", "string", "Timer name.")] + timerFields.dropFirst(),
                          result: CommandField.structure([timerID]), draftEdit: true) { state, args in
            var timer = ShowTimer(name: args.string("name"))
            try applyTimer(args, to: &timer)
            state.session.showSetup.timers.append(timer)
            return ["timer_id": timer.id]
        },
        CommandDefinition("update_timer", "Change any of a timer's settings or replace its cues. A running timer keeps running.",
                          [timerID] + timerFields, result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.timerIndex(args.string("timer_id"))
            try applyTimer(args, to: &state.session.showSetup.timers[index])
            return ["ok": true]
        },
        CommandDefinition("delete_timer", "Delete a timer. Text boxes showing it show their typed words instead.", [timerID],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.timerIndex(args.string("timer_id"))
            let id = state.session.showSetup.timers[index].id
            state.session.showSetup.timers.remove(at: index)
            state.session.live.timers[id] = nil
            return ["ok": true]
        },
        CommandDefinition("start_timer", "Start or resume a timer. A finished countdown starts over.",
                          [timerID, CommandField("restart", "boolean", "Start from the beginning even if it was paused part way.", required: false)],
                          result: PresentationCommands.wrap("timer", timerRecordSchema)) { state, args in
            try state.session.startTimer(args.string("timer_id"), restart: args.flag("restart"))
            return ["timer": state.session.timerRecord(state.session.showSetup.timers[try state.session.timerIndex(args.string("timer_id"))])]
        },
        CommandDefinition("stop_timer", "Pause a running timer where it is.", [timerID],
                          result: PresentationCommands.wrap("timer", timerRecordSchema)) { state, args in
            try state.session.stopTimer(args.string("timer_id"))
            return ["timer": state.session.timerRecord(state.session.showSetup.timers[try state.session.timerIndex(args.string("timer_id"))])]
        },
        CommandDefinition("toggle_timer", "Start a stopped timer or pause a running one, as its play button does.", [timerID],
                          result: PresentationCommands.wrap("timer", timerRecordSchema)) { state, args in
            let id = args.string("timer_id")
            if state.session.live.timers[id]?.running == true { try state.session.stopTimer(id) } else { try state.session.startTimer(id) }
            return ["timer": state.session.timerRecord(state.session.showSetup.timers[try state.session.timerIndex(id)])]
        },
        CommandDefinition("reset_timer", "Stop a timer and put it back to its full length, ready to start again. Its cues will run again.", [timerID],
                          result: PresentationCommands.wrap("timer", timerRecordSchema)) { state, args in
            let index = try state.session.timerIndex(args.string("timer_id"))
            state.session.live.timers[state.session.showSetup.timers[index].id] = nil
            return ["timer": state.session.timerRecord(state.session.showSetup.timers[index])]
        },
        CommandDefinition("adjust_timer", "Add time to or take time from a countdown or elapsed timer while it runs, such as giving the sermon two more minutes.",
                          [timerID, CommandField("seconds", "number", "Seconds to add to the time left of a countdown (negative takes time away), or to the time counted of an elapsed timer.", min: -86_400, max: 86_400)],
                          result: PresentationCommands.wrap("timer", timerRecordSchema)) { state, args in
            let index = try state.session.timerIndex(args.string("timer_id"))
            let timer = state.session.showSetup.timers[index]
            guard !timer.kind.followsClock else { throw StudioError("A timer that counts to a time of day follows the clock. Change its time instead.") }
            var run = state.session.live.timers[timer.id] ?? TimerRun()
            let seconds = args.number("seconds", default: 0)
            run.banked += timer.kind == .countdown ? -seconds : seconds
            state.session.live.timers[timer.id] = run
            return ["timer": state.session.timerRecord(timer)]
        },
        CommandDefinition("list_service_times", "List when the church meets. Timers of kind next_service count to the next of these.", [],
                          result: CommandField.structure([
                            CommandField("service_times", "array", "Service times.", items: ["type": "object"]),
                            CommandField("grace_minutes", "number", "Minutes a next-service countdown keeps counting past a start before moving on."),
                            CommandField("next_service", "string", "The service counted to now.", required: false),
                            CommandField("next_start", "string", "When it starts, ISO 8601.", required: false)
                          ]), readOnly: true) { state, _ in
            let setup = state.session.showSetup
            var record: JSONRecord = ["service_times": setup.serviceTimes.map(\.record), "grace_minutes": setup.serviceGraceMinutes]
            if let next = TimerClock.nextService(setup: setup, at: Date()) {
                record["next_service"] = next.time.name
                record["next_start"] = ISO8601DateFormatter().string(from: next.start)
            }
            return record
        },
        CommandDefinition("set_service_times", "Replace the list of service times, and optionally how long a countdown to the next service keeps counting past its start.",
                          [CommandField("service_times", "array", "Every service time.", required: false, items: CommandField.structure([
                            CommandField("id", "string", "Keep an existing ID, or omit for a new one.", required: false),
                            CommandField("name", "string", "Such as Sunday 9:00 or First service."),
                            CommandField("weekday", "integer", "1 Sunday through 7 Saturday.", min: 1, max: 7),
                            CommandField("time", "string", "24-hour time, such as 09:00.")
                          ])), CommandField("grace_minutes", "number", "Minutes past a start the countdown keeps counting.", required: false, min: 0, max: 240)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            if let records = args.raw["service_times"] as? [JSONRecord] {
                state.session.showSetup.serviceTimes = records.map { record in
                    ServiceTime(id: record["id"] as? String ?? UUID().uuidString, name: record["name"] as? String ?? "",
                                weekday: (record["weekday"] as? NSNumber)?.intValue ?? 1, time: record["time"] as? String ?? "")
                }
            }
            if let grace = args.optionalNumber("grace_minutes") { state.session.showSetup.serviceGraceMinutes = grace }
            return ["ok": true]
        }
    ]
}
