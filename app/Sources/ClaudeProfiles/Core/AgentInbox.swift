import Foundation

// Agent Inbox: every Claude Code session from every profile in one place,
// with what it's doing right now. Claude Desktop keeps a record per session
// at <data>/claude-code-sessions/<account>/<org>/local_<id>.json. After each
// turn it adds its own short summary there: whether the session is done,
// blocked on a question (and what the question is), or ready for review.
// Those records are read here; nothing is written to them.

struct AgentSession: Identifiable, Equatable {
    enum State: Int, Comparable, CaseIterable {
        case needsYou, review, working, done

        static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }

        var title: String {
            switch self {
            case .needsYou: return "Needs you"
            case .review: return "Ready for review"
            case .working: return "Working now"
            case .done: return "Done"
            }
        }

        var symbol: String {
            switch self {
            case .needsYou: return "questionmark.bubble.fill"
            case .review: return "checkmark.seal.fill"
            case .working: return "bolt.fill"
            case .done: return "checkmark.circle.fill"
            }
        }
    }

    /// local_…, the id Claude's own links use.
    let id: String
    let profileID: String
    let title: String
    let folder: String?
    let state: State
    /// The question for you, what's ready, or what was done.
    let detail: String?
    let lastActivity: Date
    /// When the turn now running began (while working).
    let turnStarted: Date?
    /// When the last turn ended.
    let turnEnded: Date?
    /// You looked at it in Claude after the last turn ended.
    let seen: Bool
    let turns: Int
    let model: String?
    /// Claude has written its summary of the latest turn (state is final).
    var summarized = false

    var continueURL: URL { URL(string: "claude://code/continue?session=\(id)")! }
    var folderName: String? { folder.map { ($0 as NSString).lastPathComponent } }

    /// Changes with every finished turn, so dismissing or notifying is per turn.
    var turnKey: String { "\(id)@\(Int((turnEnded ?? lastActivity).timeIntervalSince1970))" }

    /// "Opus 5.5" from "claude-opus-5-5".
    var modelName: String? {
        guard let model, model.hasPrefix("claude-") else { return model }
        let parts = model.dropFirst("claude-".count).split(separator: "-")
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }.joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
    }
}

enum AgentInbox {
    /// A turn that started but shows no activity for this long most likely
    /// stopped without Claude recording its end (crash, quit).
    static let staleTurn: TimeInterval = 30 * 60

    /// Reads one session record. Nil for archived, sub-agent or unreadable ones.
    static func parse(_ data: Data, profileID: String, now: Date) -> AgentSession? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = d["sessionId"] as? String, id.hasPrefix("local_"),
              (d["isArchived"] as? Bool) != true
        else { return nil }
        func date(_ key: String) -> Date? {
            (d[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        }
        func text(_ any: Any?) -> String? {
            guard let s = (any as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        let created = date("createdAt")
        guard let last = date("lastActivityAt") ?? created else { return nil }
        let turnEdge = date("lastTurnEdgeAt")
        let userFrame = date("latestUserFrameAt")
        let summary = d["postTurnSummary"] as? [String: Any]
        // A summary describes one assistant turn; if a newer turn has no
        // summary yet, it says nothing about now.
        let current = summary.map { s in
            guard let of = s["summarizes_uuid"] as? String, let lastUUID = d["lastAssistantUuid"] as? String else { return true }
            return of == lastUUID
        } ?? false
        let category = current ? summary?["status_category"] as? String : nil
        let needs = current ? text(summary?["needs_action"]) : nil
        let status = current ? text(summary?["status_detail"]) : nil
        let wrapUp = text((d["turnWrapUp"] as? [String: Any])?["description"])

        let running: Bool = {
            guard let userFrame else { return false }
            if let turnEdge, turnEdge >= userFrame { return false }
            return now.timeIntervalSince(last) < staleTurn
        }()
        let state: AgentSession.State
        let detail: String?
        if running {
            state = .working
            detail = nil
        } else if category == "blocked" {
            state = .needsYou
            detail = needs ?? status
        } else if category == "review_ready" {
            state = .review
            detail = status ?? needs
        } else {
            state = .done
            detail = status ?? wrapUp
        }
        let seen: Bool = {
            guard let focused = date("lastFocusedAt") else { return false }
            return focused >= (turnEdge ?? last)
        }()
        return AgentSession(
            id: id, profileID: profileID,
            title: text(d["title"]) ?? "Untitled session",
            folder: text(d["cwd"]) ?? text(d["originCwd"]),
            state: state, detail: detail, lastActivity: last,
            turnStarted: running ? userFrame : nil, turnEnded: turnEdge,
            seen: seen, turns: (d["completedTurns"] as? NSNumber)?.intValue ?? 0,
            model: text(d["model"]), summarized: category != nil)
    }

    /// Keeps every record it has read and re-reads only files that changed,
    /// so a scan every few seconds costs a directory listing.
    final class Scanner {
        private var cache: [String: (modified: Date, session: AgentSession?)] = [:]
        private let fm = FileManager.default

        /// Sessions active within `window`, newest first, one per id.
        func scan(_ profiles: [Profile], now: Date = Date(), window: TimeInterval = 3 * 86_400) -> [AgentSession] {
            var found: [String: AgentSession] = [:]
            var live: Set<String> = []
            let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
            for p in profiles {
                let root = p.dataDir.appendingPathComponent("claude-code-sessions", isDirectory: true)
                guard let files = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let url as URL in files where url.pathExtension == "json" && url.lastPathComponent.hasPrefix("local_") {
                    guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                          now.timeIntervalSince(modified) < window
                    else { continue }
                    let key = url.path
                    live.insert(key)
                    let session: AgentSession?
                    if let hit = cache[key], hit.modified == modified, !(hit.session?.state == .working) {
                        session = hit.session
                    } else {
                        // Working sessions are re-read each time: "working"
                        // turns stale by the clock, not by a file change.
                        session = (try? Data(contentsOf: url)).flatMap { parse($0, profileID: p.id, now: now) }
                        cache[key] = (modified, session)
                    }
                    // Claude touches old records now and then; their own
                    // activity time decides whether they're recent.
                    if let s = session, now.timeIntervalSince(s.lastActivity) < window,
                       (found[s.id]?.lastActivity ?? .distantPast) < s.lastActivity {
                        found[s.id] = s
                    }
                }
            }
            cache = cache.filter { live.contains($0.key) }
            return found.values.sorted { $0.lastActivity > $1.lastActivity }
        }
    }

    /// What changed between two scans that's worth telling you about: a
    /// session that was working and now needs you, is ready, or is done.
    struct Change: Equatable {
        let session: AgentSession
        /// How long the finished turn took, when known.
        let took: TimeInterval?
    }

    static func changes(from old: [AgentSession], to new: [AgentSession]) -> [Change] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return new.compactMap { s in
            guard let was = before[s.id], was.state == .working, s.state != .working else { return nil }
            let took = was.turnStarted.flatMap { start in s.turnEnded.map { $0.timeIntervalSince(start) } }
            return Change(session: s, took: took)
        }
    }
}
