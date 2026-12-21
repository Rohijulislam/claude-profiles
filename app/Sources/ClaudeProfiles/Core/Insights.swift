import Foundation

/// One profile's numbers for one day.
struct DayStats: Equatable {
    /// Time you were working with this profile: Claude Code activity and time
    /// its window was in front, merged so nothing counts twice.
    var active: Double = 0
    var prompts = 0
    var tokens = 0
    var sessions = 0
}

/// A Claude Code session with what happened in it.
struct SessionStat: Identifiable, Equatable {
    let id: String
    let profileID: String
    let title: String
    let cwd: String?
    let start: Double
    let end: Double
    /// Day key -> active seconds / prompts / tokens.
    let activeByDay: [String: Double]
    let promptsByDay: [String: Int]
    let tokensByDay: [String: Int]
    /// Started from Claude Code in Terminal, not the desktop app.
    var fromTerminal = false

    var project: String { cwd.map { ($0 as NSString).lastPathComponent } ?? "No folder" }

    /// The link Claude opens it with: a desktop session continues as is; a
    /// Terminal session is brought into the desktop app.
    var continueURL: URL? {
        if !fromTerminal {
            guard id.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil else { return nil }
            return URL(string: "claude://code/continue?session=\(id)")
        }
        guard id.range(of: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
                       options: .regularExpression) != nil else { return nil }
        return URL(string: "claude://resume?session=\(id)")
    }
}

/// Everything Activity shows, built from Claude Code history plus the
/// window-time log.
struct Insights: Equatable {
    /// Day key -> profile id -> stats.
    var days: [String: [String: DayStats]] = [:]
    var sessions: [SessionStat] = []
    /// Profile id -> merged active spans (for the by-hour view).
    var spans: [String: [[Double]]] = [:]
    var builtAt = Date.distantPast

    func stats(_ keys: [String]) -> [String: DayStats] {
        var out: [String: DayStats] = [:]
        for k in keys {
            for (id, d) in days[k] ?? [:] {
                var t = out[id] ?? DayStats()
                t.active += d.active; t.prompts += d.prompts; t.tokens += d.tokens; t.sessions += d.sessions
                out[id] = t
            }
        }
        return out
    }

    /// Sessions with activity in those days, most recent first.
    func sessions(in keys: [String]) -> [SessionStat] {
        let set = Set(keys)
        return sessions.filter { s in s.activeByDay.keys.contains(where: set.contains) }.sorted { $0.end > $1.end }
    }

    struct Project: Identifiable, Equatable {
        var id: String { cwd }
        let cwd: String
        var name: String
        var seconds: Double
        var prompts: Int
        var profileIDs: [String]
    }

    func projects(in keys: [String]) -> [Project] {
        let set = Set(keys)
        var map: [String: Project] = [:]
        for s in sessions {
            let secs = s.activeByDay.filter { set.contains($0.key) }.values.reduce(0, +)
            guard secs > 0 else { continue }
            let prompts = s.promptsByDay.filter { set.contains($0.key) }.values.reduce(0, +)
            let key = s.cwd ?? "—"
            var p = map[key] ?? Project(cwd: key, name: s.project, seconds: 0, prompts: 0, profileIDs: [])
            p.seconds += secs
            p.prompts += prompts
            if !p.profileIDs.contains(s.profileID) { p.profileIDs.append(s.profileID) }
            map[key] = p
        }
        return map.values.sorted { $0.seconds > $1.seconds }
    }
}

enum InsightsBuilder {
    /// `transcripts`: transcript file path -> summary (CodeHistory.refresh).
    static func build(profiles: [Profile], sessions: [CodeHistory.Session],
                      transcripts: [String: CodeHistory.FileSummary], window: ActivityLog) -> Insights {
        var out = Insights()
        let defaultID = profiles.first(where: \.isDefault)?.id ?? Profile.defaultID

        // Transcript id -> session that owns it.
        var owner: [String: CodeHistory.Session] = [:]
        for s in sessions { for t in s.transcriptIDs where owner[t] == nil { owner[t] = s } }

        // Transcript file -> profile: recorded sessions first; otherwise the
        // config folder it sits in (~/.claude is the default install, and
        // also where Claude Code in Terminal writes).
        var configOwner: [String: String] = [:]
        for p in profiles where !p.isDefault { configOwner[Paths.configDir(p.slug).path] = p.id }
        func profileFor(path: String, transcript: String) -> String {
            if let s = owner[transcript] { return s.profileID }
            for (dir, id) in configOwner where path.hasPrefix(dir + "/") { return id }
            return defaultID
        }

        // Group transcripts into sessions (a desktop session can span several
        // transcripts after a resume; a Terminal transcript is its own).
        struct Group {
            var profileID: String; var title: String; var cwd: String?
            var files: [CodeHistory.FileSummary]; var terminal = false
        }
        var groups: [String: Group] = [:]
        for (path, summary) in transcripts {
            let tid = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let pid = profileFor(path: path, transcript: tid)
            if let s = owner[tid] {
                groups[s.id, default: Group(profileID: pid, title: s.title, cwd: s.cwd ?? summary.cwd, files: [])].files.append(summary)
            } else {
                let name = summary.cwd.map { ($0 as NSString).lastPathComponent } ?? "session"
                groups[tid] = Group(profileID: pid, title: "Terminal · \(name)", cwd: summary.cwd, files: [summary], terminal: true)
            }
        }

        var codeSpans: [String: [[Double]]] = [:]
        for (id, g) in groups {
            let spans = Spans.merge(g.files.flatMap(\.allIntervals))
            guard !spans.isEmpty else { continue }
            codeSpans[g.profileID, default: []].append(contentsOf: spans)
            var prompts: [String: Int] = [:], tokens: [String: Int] = [:]
            for f in g.files {
                for (k, v) in f.prompts { prompts[k, default: 0] += v }
                for (k, v) in f.tokens { tokens[k, default: 0] += v }
            }
            let byDay = Spans.byDay(spans)
            out.sessions.append(SessionStat(id: id, profileID: g.profileID, title: g.title, cwd: g.cwd,
                                            // The trailing minute is an estimate; never in the future.
                                            start: spans.first![0], end: min(spans.last![1], Date().timeIntervalSince1970),
                                            activeByDay: byDay, promptsByDay: prompts, tokensByDay: tokens,
                                            fromTerminal: g.terminal))
            for (k, _) in byDay { out.days[k, default: [:]][g.profileID, default: DayStats()].sessions += 1 }
            for (k, v) in prompts { out.days[k, default: [:]][g.profileID, default: DayStats()].prompts += v }
            for (k, v) in tokens { out.days[k, default: [:]][g.profileID, default: DayStats()].tokens += v }
        }

        // Active time: Claude Code spans and window spans, merged per profile.
        for id in Set(codeSpans.keys).union(window.profileIDs) {
            let merged = Spans.merge((codeSpans[id] ?? []) + window.allSpans(for: id))
            out.spans[id] = merged
            for (k, secs) in Spans.byDay(merged) { out.days[k, default: [:]][id, default: DayStats()].active = secs }
        }
        out.builtAt = Date()
        return out
    }

    /// "date,profile,account,active minutes,prompts,output tokens,sessions".
    static func csv(_ insights: Insights, keys: [String], names: [String: String], accounts: [String: String]) -> String {
        func field(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" })
                ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        var lines = ["date,profile,account,active minutes,prompts,output tokens,sessions"]
        for k in keys {
            for (id, d) in (insights.days[k] ?? [:]).sorted(by: { $0.key < $1.key })
            where d.active >= 30 || d.prompts > 0 {
                lines.append([k, field(names[id] ?? id), field(accounts[id] ?? ""),
                              String(format: "%.0f", d.active / 60), "\(d.prompts)", "\(d.tokens)", "\(d.sessions)"]
                    .joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Int {
    /// "1.2M", "34K", "812".
    var compactString: String {
        let v = Double(self)
        if v >= 1_000_000 { return String(format: v >= 10_000_000 ? "%.0fM" : "%.1fM", v / 1_000_000) }
        if v >= 1_000 { return String(format: v >= 10_000 ? "%.0fK" : "%.1fK", v / 1_000) }
        return "\(self)"
    }
}
