import AppKit
import CoreGraphics
import Foundation

/// When each profile's Claude window was in front while you were at the
/// Mac, as time spans per day. Stays on this Mac, in
/// ~/Library/Application Support/claude-profiles/activity-v2.json.
struct ActivityLog: Codable, Equatable {
    /// "yyyy-MM-dd" (local) -> profile id -> [start, end] spans (seconds since 1970).
    var days: [String: [String: [[Double]]]] = [:]

    static let keepDays = 400
    /// Spans closer than this are one stretch.
    static let joinGap: Double = 15

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ date: Date) -> String { formatter.string(from: date) }
    static func date(_ key: String) -> Date? { formatter.date(from: key) }

    /// Records `seconds` of time ending at `date`.
    mutating func add(_ seconds: Double, to id: String, on date: Date) {
        guard seconds > 0 else { return }
        let end = date.timeIntervalSince1970
        let start = end - seconds
        let k = Self.key(date)
        var spans = days[k]?[id] ?? []
        if var last = spans.last, start - last[1] <= Self.joinGap {
            last[1] = max(last[1], end)
            spans[spans.count - 1] = last
        } else {
            spans.append([start, end])
        }
        days[k, default: [:]][id] = spans
    }

    /// The last `count` days ending with `end`, oldest first.
    static func dayKeys(count: Int, ending end: Date, calendar: Calendar = .current) -> [String] {
        let start = calendar.startOfDay(for: end)
        return (0..<max(1, count)).reversed().compactMap {
            calendar.date(byAdding: .day, value: -$0, to: start).map(key)
        }
    }

    func spans(on key: String, for id: String) -> [[Double]] { days[key]?[id] ?? [] }

    func seconds(on key: String, for id: String) -> Double {
        Spans.total(spans(on: key, for: id))
    }

    /// Seconds per profile over those days.
    func totals(for keys: [String]) -> [String: Double] {
        var out: [String: Double] = [:]
        for k in keys { for (id, spans) in days[k] ?? [:] { out[id, default: 0] += Spans.total(spans) } }
        return out
    }

    /// Every span a profile has, all days.
    func allSpans(for id: String) -> [[Double]] {
        days.values.flatMap { $0[id] ?? [] }
    }

    var profileIDs: Set<String> { Set(days.values.flatMap(\.keys)) }

    mutating func prune(now: Date = Date(), calendar: Calendar = .current) {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.keepDays, to: now) else { return }
        let keep = Self.key(cutoff)
        days = days.filter { $0.key >= keep }
    }
}

/// Time spans as [start, end] pairs.
enum Spans {
    /// Sorted, overlapping or touching spans joined.
    static func merge(_ spans: [[Double]]) -> [[Double]] {
        let sorted = spans.filter { $0.count == 2 && $0[1] > $0[0] }.sorted { $0[0] < $1[0] }
        var out: [[Double]] = []
        for s in sorted {
            if var last = out.last, s[0] <= last[1] {
                last[1] = max(last[1], s[1])
                out[out.count - 1] = last
            } else {
                out.append(s)
            }
        }
        return out
    }

    static func total(_ spans: [[Double]]) -> Double {
        merge(spans).reduce(0) { $0 + ($1[1] - $1[0]) }
    }

    /// Seconds per local day, a span crossing midnight split between days.
    static func byDay(_ spans: [[Double]], calendar: Calendar = .current) -> [String: Double] {
        var out: [String: Double] = [:]
        for s in merge(spans) {
            var start = s[0]
            while start < s[1] {
                let date = Date(timeIntervalSince1970: start)
                let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!.timeIntervalSince1970
                let end = min(s[1], next)
                out[ActivityLog.key(date), default: 0] += end - start
                start = end
            }
        }
        return out
    }

    /// Seconds in each hour of the day (0–23), local time, within [from, to).
    static func byHour(_ spans: [[Double]], from: Double, to: Double, calendar: Calendar = .current) -> [Double] {
        var out = [Double](repeating: 0, count: 24)
        for s in merge(spans) {
            var start = max(s[0], from)
            let stop = min(s[1], to)
            while start < stop {
                let date = Date(timeIntervalSince1970: start)
                let hour = calendar.component(.hour, from: date)
                let hourStart = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!.timeIntervalSince1970
                let end = min(stop, hourStart + 3600)
                out[hour] += end - start
                start = end
            }
        }
        return out
    }
}

enum ActivityFile {
    static var url: URL { Paths.toolDir.appendingPathComponent("activity-v2.json") }

    static func load() -> ActivityLog {
        guard let data = try? Data(contentsOf: url),
              let log = try? JSONDecoder().decode(ActivityLog.self, from: data) else { return ActivityLog() }
        return log
    }

    static func save(_ log: ActivityLog) {
        try? FileManager.default.createDirectory(at: Paths.toolDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(log) { try? data.write(to: url, options: .atomic) }
    }
}

/// Decides, every few seconds, which profile (if any) gets the time.
enum ActivityClock {
    /// Seconds without keyboard or mouse input before time stops counting.
    /// Long enough to read a reply or watch Claude work.
    static let idleLimit: Double = 300
    /// One tick never counts more than this: sleep or a stalled timer adds nothing.
    static let maxTick: Double = 10

    static var idleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                eventType: CGEventType(rawValue: ~0)!)
    }

    /// The profile whose Claude is in front, from the running pids.
    static func frontProfile(running: [String: pid_t]) -> String? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return running.first { $0.value == pid }?.key
    }

    static func credit(elapsed: Double, idle: Double, locked: Bool) -> Double {
        guard !locked, idle < idleLimit else { return 0 }
        return min(max(0, elapsed), maxTick)
    }
}

extension Double {
    /// "3h 12m", "45m", "<1m".
    var durationString: String {
        let minutes = Int((self / 60).rounded())
        if minutes < 1 { return self > 0 ? "<1m" : "0m" }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}
