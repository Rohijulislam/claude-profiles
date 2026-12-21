import Foundation

/// Reads each profile's Claude Code history so Activity has real numbers from
/// day one: when you worked (message timestamps), the prompts you sent, the
/// tokens Claude wrote, and which project each session was in.
///
/// Sessions belong to a profile through its own session records
/// (<data>/claude-code-sessions/**.json → cliSessionId), and the transcripts
/// live in ~/.claude/projects or the profile's claude-config/projects.
/// Transcripts can total gigabytes, so each file is read once and then only
/// from where the last read stopped; results are cached on disk.
enum CodeHistory {
    /// Two events further apart than this are separate stretches of work.
    static let gap: Double = 5 * 60
    /// A lone event still counts as a minute of work.
    static let tail: Double = 60
    /// Transcripts untouched for longer aren't read on a fresh index.
    static let horizonDays = 90

    // MARK: Per-file summary

    struct FileSummary: Codable, Equatable {
        var size: Int64 = 0
        var modified: Double = 0
        /// Bytes consumed (complete lines only).
        var offset: Int64 = 0
        /// Closed stretches of work, [start, end] in seconds since 1970.
        var intervals: [[Double]] = []
        /// The stretch still open at the end of the file.
        var current: [Double]?
        /// Day key -> prompts you sent.
        var prompts: [String: Int] = [:]
        /// Day key -> output tokens.
        var tokens: [String: Int] = [:]
        var lastMessageID: String?
        var cwd: String?
        var firstEvent: Double?
        var lastEvent: Double?

        var allIntervals: [[Double]] { intervals + (current.map { [[$0[0], $0[1] + CodeHistory.tail]] } ?? []) }
    }

    /// What one transcript line can tell us; everything else is skipped.
    struct Line: Decodable {
        let type: String?
        let timestamp: String?
        let isMeta: Bool?
        let cwd: String?
        let message: Message?

        struct Message: Decodable {
            let id: String?
            let content: Content?
            let usage: Usage?
        }

        struct Usage: Decodable { let output_tokens: Int? }

        enum Content: Decodable {
            case text(String)
            case parts([Part])

            struct Part: Decodable { let type: String? }

            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let s = try? c.decode(String.self) { self = .text(s) } else { self = .parts((try? c.decode([Part].self)) ?? []) }
            }
        }
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain = ISO8601DateFormatter()

    static func parseDate(_ s: String) -> Double? {
        (iso.date(from: s) ?? isoPlain.date(from: s))?.timeIntervalSince1970
    }

    /// True for text you typed, not tool results, command output or reminders.
    static func isPrompt(_ content: Line.Content?) -> Bool {
        switch content {
        case .text(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return false }
            for prefix in ["<local-command", "<command-", "Caveat:", "<system-reminder>", "[Request interrupted"]
            where t.hasPrefix(prefix) { return false }
            return true
        case .parts(let parts):
            let kinds = Set(parts.compactMap(\.type))
            return kinds.contains("text") && !kinds.contains("tool_result")
        case nil:
            return false
        }
    }

    private static let messageMarkers = [Data("\"type\":\"user\"".utf8), Data("\"type\":\"assistant\"".utf8)]
    private static let decoder = JSONDecoder()

    /// Reads new complete lines of `url` into `summary`.
    static func update(_ summary: inout FileSummary, from url: URL, size: Int64, modified: Double) {
        if size < summary.offset { summary = FileSummary() }  // rewritten: start over
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: UInt64(summary.offset))
        let chunkSize = 16 << 20
        var pending = Data()
        while let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let nl = pending[start...].firstIndex(of: 0x0A) {
                consume(pending[start..<nl], into: &summary)
                summary.offset += Int64(nl - start + 1)
                start = pending.index(after: nl)
            }
            pending = Data(pending[start...])
        }
        summary.size = size
        summary.modified = modified
    }

    private static func consume(_ line: Data, into s: inout FileSummary) {
        // Most bytes are request blobs and tool output; skip any line that
        // isn't a user or assistant message before decoding JSON.
        guard line.count > 2, messageMarkers.contains(where: { line.range(of: $0) != nil }),
              let entry = try? decoder.decode(Line.self, from: line),
              entry.type == "user" || entry.type == "assistant",
              let stamp = entry.timestamp, let t = parseDate(stamp) else { return }
        if s.cwd == nil, let cwd = entry.cwd { s.cwd = cwd }
        s.firstEvent = min(s.firstEvent ?? t, t)
        s.lastEvent = max(s.lastEvent ?? t, t)

        if var open = s.current, t - open[1] <= gap, t >= open[0] {
            open[1] = max(open[1], t)
            s.current = open
        } else {
            if let open = s.current { s.intervals.append([open[0], open[1] + tail]) }
            s.current = [t, t]
        }

        let day = ActivityLog.key(Date(timeIntervalSince1970: t))
        if entry.type == "user", entry.isMeta != true, isPrompt(entry.message?.content) {
            s.prompts[day, default: 0] += 1
        }
        if entry.type == "assistant", let id = entry.message?.id, id != s.lastMessageID {
            // A reply is written as several lines sharing one id and one usage.
            s.lastMessageID = id
            s.tokens[day, default: 0] += entry.message?.usage?.output_tokens ?? 0
        }
    }

    // MARK: Sessions

    /// A Claude Code session as the desktop app recorded it.
    struct Session: Equatable, Identifiable {
        let id: String
        let profileID: String
        let title: String
        let cwd: String?
        let transcriptIDs: [String]
    }

    /// The sessions recorded in a profile's data folder.
    static func sessions(for profile: Profile) -> [Session] {
        let root = profile.dataDir.appendingPathComponent("claude-code-sessions")
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [Session] = []
        for case let url as URL in walker where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cli = json["cliSessionId"] as? String else { continue }
            let prior = (json["priorCliSessionIds"] as? [String]) ?? []
            out.append(Session(id: (json["sessionId"] as? String) ?? cli,
                               profileID: profile.id,
                               title: (json["title"] as? String) ?? "Untitled session",
                               cwd: json["cwd"] as? String,
                               transcriptIDs: [cli] + prior))
        }
        return out
    }

    /// Where a profile's Claude Code keeps transcripts.
    static func transcriptRoots(_ profiles: [Profile]) -> [URL] {
        var roots = [Paths.home.appendingPathComponent(".claude/projects")]
        for p in profiles where !p.isDefault {
            roots.append(Paths.configDir(p.slug).appendingPathComponent("projects"))
        }
        return roots
    }

    // MARK: Index

    struct Index: Codable {
        var version = 1
        var files: [String: FileSummary] = [:]
    }

    static var indexURL: URL { Paths.toolDir.appendingPathComponent("code-history.json") }

    static func loadIndex() -> Index {
        guard let data = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(Index.self, from: data), index.version == 1 else { return Index() }
        return index
    }

    static func saveIndex(_ index: Index) {
        try? FileManager.default.createDirectory(at: Paths.toolDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(index) { try? data.write(to: indexURL, options: .atomic) }
    }

    /// Brings the index up to date with every transcript, reading only what
    /// changed. Returns transcript path -> summary.
    static func refresh(_ profiles: [Profile], progress: (Double) -> Void = { _ in }) -> [String: FileSummary] {
        var index = loadIndex()
        let horizon = Date().addingTimeInterval(-Double(horizonDays) * 86_400).timeIntervalSince1970
        var files: [(URL, Int64, Double)] = []
        for root in transcriptRoots(profiles) {
            guard let projects = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for project in projects {
                guard let list = try? FileManager.default.contentsOfDirectory(
                    at: project, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                for url in list where url.pathExtension == "jsonl" {
                    let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    let modified = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
                    guard modified >= horizon || index.files[url.path] != nil else { continue }
                    files.append((url, Int64(v?.fileSize ?? 0), modified))
                }
            }
        }
        let work = files.filter { url, size, modified in
            let old = index.files[url.path]
            return old == nil || old!.size != size || old!.modified != modified
        }
        let totalBytes = max(1, work.reduce(Int64(0)) { $0 + max(0, $1.1 - (index.files[$1.0.path]?.offset ?? 0)) })
        var done: Int64 = 0
        for (url, size, modified) in work {
            var s = index.files[url.path] ?? FileSummary()
            let before = s.offset
            update(&s, from: url, size: size, modified: modified)
            index.files[url.path] = s
            done += max(0, s.offset - before)
            progress(Double(done) / Double(totalBytes))
        }
        let present = Set(files.map { $0.0.path })
        index.files = index.files.filter { present.contains($0.key) || $0.value.modified >= horizon }
        if !work.isEmpty { saveIndex(index) }
        progress(1)
        return index.files
    }
}
