import XCTest
@testable import ClaudeProfiles

final class ActivityTests: XCTestCase {
    private let cal = Calendar.current
    private func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: Date()))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    func testTicksJoinIntoOneSpan() {
        var log = ActivityLog()
        let t = at(0, 10)
        for i in 1...12 { log.add(5, to: "Work", on: t.addingTimeInterval(Double(i) * 5)) }   // 1 minute of ticks
        log.add(5, to: "Work", on: t.addingTimeInterval(600))                                 // later, separate
        let k = ActivityLog.key(t)
        XCTAssertEqual(log.spans(on: k, for: "Work").count, 2)
        XCTAssertEqual(log.seconds(on: k, for: "Work"), 65, accuracy: 0.001)
        XCTAssertEqual(log.totals(for: [k])["Work"] ?? 0, 65, accuracy: 0.001)
    }

    func testSpansMergeOverlapsAndSplitAtMidnight() {
        let a = at(-1, 23, 30).timeIntervalSince1970
        let spans: [[Double]] = [[a, a + 3600], [a + 1800, a + 2400], [a + 7200, a + 7260]]
        XCTAssertEqual(Spans.merge(spans).count, 2)
        XCTAssertEqual(Spans.total(spans), 3660, accuracy: 0.001)
        let byDay = Spans.byDay(spans)
        XCTAssertEqual(byDay[ActivityLog.key(at(-1, 12))] ?? 0, 1800, accuracy: 0.001)
        XCTAssertEqual(byDay[ActivityLog.key(at(0, 12))] ?? 0, 1860, accuracy: 0.001)
        let hours = Spans.byHour(spans, from: at(0, 0).timeIntervalSince1970, to: at(1, 0).timeIntervalSince1970)
        XCTAssertEqual(hours[0], 1800, accuracy: 0.001)
        XCTAssertEqual(hours[1], 60, accuracy: 0.001)
    }

    func testDayKeysAreOldestFirstAndConsecutive() {
        let keys = ActivityLog.dayKeys(count: 3, ending: at(0, 10))
        XCTAssertEqual(keys, [ActivityLog.key(at(-2, 10)), ActivityLog.key(at(-1, 10)), ActivityLog.key(at(0, 10))])
    }

    func testPruneDropsOnlyOldDays() {
        var log = ActivityLog()
        log.add(60, to: "Work", on: at(-(ActivityLog.keepDays + 5), 10))
        log.add(60, to: "Work", on: at(-3, 10))
        log.prune()
        XCTAssertEqual(log.days.count, 1)
    }

    func testCreditStopsWhenIdleOrLockedAndIsCapped() {
        XCTAssertEqual(ActivityClock.credit(elapsed: 5, idle: 3, locked: false), 5)
        XCTAssertEqual(ActivityClock.credit(elapsed: 5, idle: 200, locked: false), 5, "reading a reply still counts")
        XCTAssertEqual(ActivityClock.credit(elapsed: 5, idle: 900, locked: false), 0)
        XCTAssertEqual(ActivityClock.credit(elapsed: 5, idle: 3, locked: true), 0)
        XCTAssertEqual(ActivityClock.credit(elapsed: 3600, idle: 3, locked: false), ActivityClock.maxTick, "after sleep")
    }

    func testDurationStrings() {
        XCTAssertEqual(Double(0).durationString, "0m")
        XCTAssertEqual(Double(20).durationString, "<1m")
        XCTAssertEqual(Double(45 * 60).durationString, "45m")
        XCTAssertEqual(Double(3 * 3600 + 12 * 60).durationString, "3h 12m")
        XCTAssertEqual(1_234_567.compactString, "1.2M")
        XCTAssertEqual(34_500.compactString, "34K")
        XCTAssertEqual(812.compactString, "812")
    }
}

final class CodeHistoryTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("code-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func stamp(_ t: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: t)
    }

    private func user(_ text: String, _ t: Date, meta: Bool = false) -> String {
        let m = meta ? ",\"isMeta\":true" : ""
        let content = try! String(data: JSONEncoder().encode(text), encoding: .utf8)!
        return "{\"parentUuid\":null,\"type\":\"user\"\(m),\"cwd\":\"/tmp/Acme\",\"message\":{\"role\":\"user\",\"content\":\(content)},\"timestamp\":\"\(stamp(t))\"}"
    }
    private func toolResult(_ t: Date) -> String {
        "{\"parentUuid\":\"x\",\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"content\":\"big output\"}]},\"timestamp\":\"\(stamp(t))\"}"
    }
    private func assistant(_ id: String, tokens: Int, _ t: Date) -> String {
        "{\"parentUuid\":\"x\",\"message\":{\"id\":\"\(id)\",\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"hi\"}],\"usage\":{\"output_tokens\":\(tokens)}},\"type\":\"assistant\",\"timestamp\":\"\(stamp(t))\"}"
    }

    func testReadsPromptsTokensAndStretchesIncrementally() throws {
        let t0 = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date())!
        let url = dir.appendingPathComponent("abc.jsonl")
        let first = [
            user("Fix the login bug", t0),
            assistant("m1", tokens: 400, t0.addingTimeInterval(10)),
            assistant("m1", tokens: 400, t0.addingTimeInterval(12)),          // same reply, second block
            toolResult(t0.addingTimeInterval(20)),
            assistant("m2", tokens: 100, t0.addingTimeInterval(120)),
            user("<local-command-stdout>ok</local-command-stdout>", t0.addingTimeInterval(130)),
            user("Caveat: generated", t0.addingTimeInterval(131), meta: true),
            "{\"type\":\"api-request-blob\",\"blob\":\"…\\\"type\\\":\\\"user\\\"…\"}",
        ].joined(separator: "\n") + "\n"
        try first.write(to: url, atomically: true, encoding: .utf8)
        var s = CodeHistory.FileSummary()
        CodeHistory.update(&s, from: url, size: Int64(first.utf8.count), modified: 1)
        let day = ActivityLog.key(t0)
        XCTAssertEqual(s.prompts[day], 1)
        XCTAssertEqual(s.tokens[day], 500)
        XCTAssertEqual(s.cwd, "/tmp/Acme")
        XCTAssertEqual(Spans.total(s.allIntervals), 131 + CodeHistory.tail, accuracy: 0.01)

        // Claude keeps writing: a new prompt after a long break, and a line
        // that isn't finished yet.
        let more = user("Now add tests", t0.addingTimeInterval(3600)) + "\n" + assistant("m3", tokens: 50, t0.addingTimeInterval(3605)) + "\n{\"type\":\"user\",\"partial"
        let h = try FileHandle(forWritingTo: url); try h.seekToEnd(); try h.write(contentsOf: Data(more.utf8)); try h.close()
        let size = Int64((first + more).utf8.count)
        CodeHistory.update(&s, from: url, size: size, modified: 2)
        XCTAssertEqual(s.prompts[day], 2)
        XCTAssertEqual(s.tokens[day], 550)
        XCTAssertEqual(Spans.merge(s.allIntervals).count, 2, "an hour's gap starts a new stretch")
        XCTAssertLessThan(s.offset, size, "the unfinished line waits for next time")
    }

    func testInsightsCreditTheRightProfileWithoutDoubleCounting() {
        let t0 = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
        let day = ActivityLog.key(Date(timeIntervalSince1970: t0))
        let main = Profile(slug: "", displayName: "Default", color: .orange, note: "", typeID: nil, createdAt: nil,
                           lastUsed: nil, dataDir: URL(fileURLWithPath: "/tmp/Claude"), isDefault: true)
        let work = Profile(slug: "Work", displayName: "Work", color: .blue, note: "", typeID: nil, createdAt: nil,
                           lastUsed: nil, dataDir: URL(fileURLWithPath: "/tmp/Claude-Work"), isDefault: false)
        var a = CodeHistory.FileSummary(); a.intervals = [[t0, t0 + 1800]]; a.prompts = [day: 4]; a.tokens = [day: 1000]
        var b = CodeHistory.FileSummary(); b.intervals = [[t0 + 7200, t0 + 7800]]; b.prompts = [day: 2]
        let sessions = [CodeHistory.Session(id: "s1", profileID: "Work", title: "Login bug", cwd: "/tmp/Acme", transcriptIDs: ["aaa"])]
        var window = ActivityLog()
        // Work's window was in front during the Code session and 10 minutes after.
        window.days[day] = ["Work": [[t0 + 600, t0 + 2400]]]
        let insights = InsightsBuilder.build(
            profiles: [main, work], sessions: sessions,
            transcripts: ["/home/.claude/projects/x/aaa.jsonl": a, "/home/.claude/projects/y/bbb.jsonl": b],
            window: window)
        let w = insights.days[day]?["Work"], d = insights.days[day]?[Profile.defaultID]
        XCTAssertEqual(w?.active ?? 0, 2400, accuracy: 0.01, "30 min of Code + 10 more in the window, overlap once")
        XCTAssertEqual(w?.prompts, 4)
        XCTAssertEqual(w?.tokens, 1000)
        XCTAssertEqual(w?.sessions, 1)
        XCTAssertEqual(d?.active ?? 0, 600, accuracy: 0.01, "an unrecorded transcript is Terminal use on the default install")
        XCTAssertEqual(insights.projects(in: [day]).first?.name, "Acme")
        XCTAssertEqual(Set(insights.sessions(in: [day]).map(\.title)), ["Login bug", "Terminal · session"])
        let csv = InsightsBuilder.csv(insights, keys: [day], names: ["Work": "Work, Inc"], accounts: [:])
        XCTAssertTrue(csv.contains("\(day),\"Work, Inc\",,40,4,1000,1"))
    }
}

final class ResourceTests: XCTestCase {
    func testSumsWholeProcessTreePerProfile() {
        let ps = """
          1     0   1000  0.0
        100     1 200000  5.5
        101   100 300000 10.0
        102   101  50000  1.5
        200     1 100000  2.0
        201   200  40000  0.5
        300     1 999999 50.0
        """
        let usage = Resources.aggregate(Resources.parse(ps), roots: ["Work": 100, "__default__": 200, "Gone": 999])
        XCTAssertEqual(usage["Work"], ResourceUsage(memory: 550_000 * 1024, cpu: 17, processes: 3))
        XCTAssertEqual(usage["__default__"], ResourceUsage(memory: 140_000 * 1024, cpu: 2.5, processes: 2))
        XCTAssertNil(usage["Gone"], "a pid that isn't running has no usage")
    }

    func testParsesCommaDecimalsAndSkipsJunk() {
        let rows = Resources.parse("  5  1  2048  3,5\nnot a row\n")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].cpu, 3.5)
    }
}
