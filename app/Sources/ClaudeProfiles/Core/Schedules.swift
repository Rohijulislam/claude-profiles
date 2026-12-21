import Darwin
import Foundation

// Scheduled prompts: a prompt, an account, a project folder and a time. At
// that time Claude Code runs the prompt in that folder as that account,
// headless (claude -p), and the answer is kept with the run.
//
// Timing is launchd's: one agent whose StartCalendarInterval lists every
// schedule's minute. It fires at that minute whether or not this app is
// open, and after sleep it fires once on wake, so a run missed while the Mac
// slept happens then. Each fire starts `ClaudeProfiles schedule run-due`,
// which starts every run that's due as its own process. A run claims its
// time slot by creating its record exclusively, so the same slot never runs
// twice, whoever asks.

struct ScheduledPrompt: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var prompt: String
    var profileID: String
    var folder: String
    var schedule: Schedule
    var permission: RunPermission = .auto
    /// nil = the account's default model; otherwise an alias like "opus".
    var model: String?
    var enabled = true
    var notify = true
    /// Missed while the Mac slept or was off: run when it's back (within 12 h).
    var catchUp = true
    var maxMinutes = 60
    var createdAt = Date()
}

enum RunPermission: String, Codable, CaseIterable, Identifiable {
    case readOnly, edits, auto
    var id: String { rawValue }

    /// claude --permission-mode
    var mode: String {
        switch self {
        case .readOnly: return "plan"
        case .edits: return "acceptEdits"
        case .auto: return "auto"
        }
    }

    var title: String {
        switch self {
        case .readOnly: return "Read only"
        case .edits: return "Edit files"
        case .auto: return "Auto"
        }
    }

    var detail: String {
        switch self {
        case .readOnly: return "Claude reads and reports. It changes nothing."
        case .edits: return "Claude can edit files in the folder. Commands that need approval are skipped."
        case .auto: return "Claude approves safe actions itself and blocks risky ones. Best for unattended runs."
        }
    }
}

enum Schedule: Codable, Equatable {
    case once(Date)
    case daily(hour: Int, minute: Int)
    case weekdays(hour: Int, minute: Int)
    /// weekday: 1 = Sunday … 7 = Saturday (Calendar's numbering).
    case weekly(weekday: Int, hour: Int, minute: Int)

    var time: (hour: Int, minute: Int) {
        switch self {
        case .once(let d):
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            return (c.hour ?? 0, c.minute ?? 0)
        case .daily(let h, let m), .weekdays(let h, let m), .weekly(_, let h, let m): return (h, m)
        }
    }

    /// The fire times between `start` (exclusive) and `end` (inclusive).
    func fires(after start: Date, through end: Date, calendar: Calendar = .current) -> [Date] {
        guard end > start else { return [] }
        switch self {
        case .once(let d):
            let d = calendar.date(bySetting: .second, value: 0, of: d) ?? d
            let exact = calendar.date(from: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: d)) ?? d
            return exact > start && exact <= end ? [exact] : []
        default:
            var out: [Date] = []
            var day = calendar.startOfDay(for: start)
            let last = calendar.startOfDay(for: end)
            while day <= last, out.count < 400 {
                if matches(day, calendar),
                   let fire = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day),
                   fire > start, fire <= end {
                    out.append(fire)
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            return out
        }
    }

    private func matches(_ day: Date, _ calendar: Calendar) -> Bool {
        let wd = calendar.component(.weekday, from: day)
        switch self {
        case .once: return true
        case .daily: return true
        case .weekdays: return (2...6).contains(wd)
        case .weekly(let w, _, _): return wd == w
        }
    }

    /// The next fire after `date`, looking up to a few weeks ahead.
    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        fires(after: date, through: date.addingTimeInterval(15 * 86_400), calendar: calendar).first
            ?? (isOnce ? nil : fires(after: date, through: date.addingTimeInterval(400 * 86_400), calendar: calendar).first)
    }

    var isOnce: Bool { if case .once = self { return true }; return false }

    /// launchd StartCalendarInterval entries (its weekday: 0 = Sunday).
    var launchdIntervals: [[String: Int]] {
        let (h, m) = time
        switch self {
        case .once(let d):
            let c = Calendar.current.dateComponents([.month, .day], from: d)
            return [["Month": c.month ?? 1, "Day": c.day ?? 1, "Hour": h, "Minute": m]]
        case .daily:
            return [["Hour": h, "Minute": m]]
        case .weekdays:
            return (1...5).map { ["Weekday": $0, "Hour": h, "Minute": m] }
        case .weekly(let w, _, _):
            return [["Weekday": w - 1, "Hour": h, "Minute": m]]
        }
    }

    /// "Every weekday at 9:00 AM", "Once on Dec 14 at 3:00 PM".
    var summary: String {
        let (h, m) = time
        let clock = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())?
            .formatted(date: .omitted, time: .shortened) ?? "\(h):\(m)"
        switch self {
        case .once(let d): return "Once on \(d.formatted(.dateTime.month(.abbreviated).day())) at \(clock)"
        case .daily: return "Every day at \(clock)"
        case .weekdays: return "Every weekday at \(clock)"
        case .weekly(let w, _, _):
            let name = Calendar.current.weekdaySymbols[(w - 1 + 7) % 7]
            return "Every \(name) at \(clock)"
        }
    }
}

struct ScheduleRun: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case running, succeeded, failed, stopped }

    /// "<task>-<fire epoch>" for scheduled runs (the claim), "<task>-now-<epoch>" for Run Now.
    let id: String
    let taskID: String
    let fireAt: Date
    var manual = false
    var started = Date()
    var finished: Date?
    var status: Status = .running
    var pid: Int32?
    var sessionID: String?
    /// Claude's final answer.
    var result: String?
    var error: String?
    var turns: Int?
    var durationMs: Int?
    /// The prompt and folder as they were when it ran.
    var prompt: String = ""
    var folder: String = ""
    var profileID: String = ""

    var logURL: URL { Schedules.runsDir.appendingPathComponent("\(id).log") }
    var isRunning: Bool { status == .running }
}

/// Files: schedules.json and schedule-runs/<run>.json (+ .log) in the app's
/// support folder.
enum Schedules {
    /// Tests point this at a scratch folder.
    static var root: URL = Paths.toolDir
    static var file: URL { root.appendingPathComponent("schedules.json") }
    static var runsDir: URL { root.appendingPathComponent("schedule-runs", isDirectory: true) }
    static let catchUpWindow: TimeInterval = 12 * 3600
    /// A launchd fire is "on time" within this; later counts as catching up.
    static let onTimeWindow: TimeInterval = 5 * 60

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    static func load() -> [ScheduledPrompt] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? decoder.decode([ScheduledPrompt].self, from: data)) ?? []
    }

    static func save(_ tasks: [ScheduledPrompt]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(tasks).write(to: file, options: .atomic)
    }

    static func runs() -> [ScheduleRun] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: runsDir, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? decoder.decode(ScheduleRun.self, from: $0) } }
            .sorted { $0.started > $1.started }
    }

    static func save(_ run: ScheduleRun) {
        guard let data = try? encoder.encode(run) else { return }
        try? data.write(to: runsDir.appendingPathComponent("\(run.id).json"), options: .atomic)
    }

    /// Creates the run's record only if no one has: the claim on that slot.
    static func claim(_ run: ScheduleRun) -> Bool {
        try? FileManager.default.createDirectory(at: runsDir, withIntermediateDirectories: true)
        guard let data = try? encoder.encode(run) else { return false }
        let path = runsDir.appendingPathComponent("\(run.id).json").path
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) } == data.count
    }

    static func deleteRuns(of taskID: String) {
        for r in runs() where r.taskID == taskID {
            try? FileManager.default.removeItem(at: runsDir.appendingPathComponent("\(r.id).json"))
            try? FileManager.default.removeItem(at: r.logURL)
        }
    }

    /// What should start now: each enabled task's latest fire that hasn't run,
    /// if it's recent enough (on time, or within the catch-up window).
    static func due(_ tasks: [ScheduledPrompt], runs: [ScheduleRun], now: Date) -> [(ScheduledPrompt, Date)] {
        tasks.compactMap { t in
            guard t.enabled else { return nil }
            let window = t.catchUp ? catchUpWindow : onTimeWindow
            let since = max(t.createdAt, now.addingTimeInterval(-window))
            guard let fire = t.schedule.fires(after: since, through: now).last else { return nil }
            let id = runID(t.id, fire)
            guard !runs.contains(where: { $0.id == id }) else { return nil }
            return (t, fire)
        }
    }

    static func runID(_ taskID: String, _ fire: Date) -> String { "\(taskID)-\(Int(fire.timeIntervalSince1970))" }
}
