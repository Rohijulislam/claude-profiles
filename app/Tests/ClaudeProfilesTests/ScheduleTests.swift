import XCTest
@testable import ClaudeProfiles

final class ScheduleTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Dhaka")!
        return c
    }()
    private var scratch: URL!
    private var savedRoot: URL!

    override func setUp() {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("schedules-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        savedRoot = Schedules.root
        Schedules.root = scratch
    }

    override func tearDown() {
        Schedules.root = savedRoot
        UserDefaults.standard.removeObject(forKey: "claudeCLIPath")
        try? FileManager.default.removeItem(at: scratch)
    }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // Sunday 13 Dec 2026.
    func testWeekdaysSkipTheWeekend() {
        let fires = Schedule.weekdays(hour: 9, minute: 0).fires(after: date(2026, 12, 12, 0, 0), through: date(2026, 12, 16, 23, 0), calendar: cal)
        XCTAssertEqual(fires, [date(2026, 12, 14, 9, 0), date(2026, 12, 15, 9, 0), date(2026, 12, 16, 9, 0)])
    }

    func testDailyWeeklyAndOnce() {
        let start = date(2026, 12, 13, 10, 0)
        XCTAssertEqual(Schedule.daily(hour: 9, minute: 30).next(after: start, calendar: cal), date(2026, 12, 14, 9, 30))
        XCTAssertEqual(Schedule.daily(hour: 23, minute: 0).next(after: start, calendar: cal), date(2026, 12, 13, 23, 0))
        // Friday is 6.
        XCTAssertEqual(Schedule.weekly(weekday: 6, hour: 16, minute: 0).next(after: start, calendar: cal), date(2026, 12, 18, 16, 0))
        let once = Schedule.once(date(2026, 12, 13, 15, 45))
        XCTAssertEqual(once.next(after: start, calendar: cal), date(2026, 12, 13, 15, 45))
        XCTAssertNil(once.next(after: date(2026, 12, 13, 16, 0), calendar: cal))
        XCTAssertTrue(once.isOnce)
    }

    func testLaunchdIntervals() {
        XCTAssertEqual(Schedule.daily(hour: 7, minute: 5).launchdIntervals, [["Hour": 7, "Minute": 5]])
        XCTAssertEqual(Schedule.weekdays(hour: 9, minute: 0).launchdIntervals.map { $0["Weekday"]! }, [1, 2, 3, 4, 5])
        // Calendar's Sunday is 1; launchd's is 0.
        XCTAssertEqual(Schedule.weekly(weekday: 1, hour: 8, minute: 0).launchdIntervals, [["Weekday": 0, "Hour": 8, "Minute": 0]])
        XCTAssertEqual(Schedule.once(Date()).launchdIntervals.first?.keys.sorted(), ["Day", "Hour", "Minute", "Month"])
    }

    private func task(_ schedule: Schedule, created: Date, catchUp: Bool = true, enabled: Bool = true) -> ScheduledPrompt {
        ScheduledPrompt(id: "t1", name: "Test", prompt: "hi", profileID: Profile.defaultID, folder: "/tmp",
                        schedule: schedule, enabled: enabled, catchUp: catchUp, createdAt: created)
    }

    func testDueOnTimeOnceOnly() {
        let t = task(.daily(hour: 9, minute: 0), created: date(2026, 12, 10, 0, 0))
        let now = Date(timeIntervalSince1970: date(2026, 12, 14, 9, 0).timeIntervalSince1970 + 3)
        // `due` uses the system calendar; build the fire the same way.
        let due = Schedules.due([t], runs: [], now: now)
        XCTAssertEqual(due.count, 1)
        let fire = due[0].1
        let ran = ScheduleRun(id: Schedules.runID("t1", fire), taskID: "t1", fireAt: fire)
        XCTAssertTrue(Schedules.due([t], runs: [ran], now: now).isEmpty)
    }

    func testDueRespectsCreationPauseAndCatchUp() {
        let fire = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_797_000_000))!
        let sched = Schedule.daily(hour: 9, minute: 0)
        // Made after the time passed: doesn't fire for it.
        XCTAssertTrue(Schedules.due([task(sched, created: fire.addingTimeInterval(60))], runs: [], now: fire.addingTimeInterval(120)).isEmpty)
        // Paused.
        XCTAssertTrue(Schedules.due([task(sched, created: fire.addingTimeInterval(-86_400), enabled: false)], runs: [], now: fire.addingTimeInterval(1)).isEmpty)
        // Asleep for 3 hours: catches up, unless told not to.
        let late = fire.addingTimeInterval(3 * 3600)
        XCTAssertEqual(Schedules.due([task(sched, created: fire.addingTimeInterval(-86_400))], runs: [], now: late).first?.1, fire)
        XCTAssertTrue(Schedules.due([task(sched, created: fire.addingTimeInterval(-86_400), catchUp: false)], runs: [], now: late).isEmpty)
        // Too long ago (over 12 h): skipped.
        XCTAssertTrue(Schedules.due([task(sched, created: fire.addingTimeInterval(-86_400 * 3))], runs: [], now: fire.addingTimeInterval(13 * 3600)).isEmpty)
    }

    func testClaimIsExclusive() {
        let run = ScheduleRun(id: "t1-100", taskID: "t1", fireAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(Schedules.claim(run))
        XCTAssertFalse(Schedules.claim(run))
        XCTAssertEqual(Schedules.runs().map(\.id), ["t1-100"])
    }

    func testSchedulesRoundTrip() throws {
        let t = task(.weekly(weekday: 3, hour: 14, minute: 30), created: Date(timeIntervalSince1970: 1_797_000_000))
        try Schedules.save([t])
        XCTAssertEqual(Schedules.load(), [t])
    }

    func testArguments() {
        var t = task(.daily(hour: 9, minute: 0), created: Date())
        t.prompt = "-v is not a flag here"
        t.permission = .readOnly
        t.model = "opus"
        let args = ScheduleRunner.arguments(t)
        XCTAssertEqual(args[0], "-p")
        XCTAssertEqual(args[1], " -v is not a flag here")
        XCTAssertEqual(args[args.firstIndex(of: "--permission-mode")! + 1], "plan")
        XCTAssertEqual(args[args.firstIndex(of: "--model")! + 1], "opus")
        XCTAssertEqual(args[args.firstIndex(of: "--output-format")! + 1], "stream-json")
        XCTAssertEqual(RunPermission.auto.mode, "auto")
        XCTAssertEqual(RunPermission.edits.mode, "acceptEdits")
    }

    func testStreamParserAcrossChunks() {
        var p = ScheduleRunner.StreamParser()
        let lines = """
        {"type":"system","subtype":"init","session_id":"s-123"}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Looking at the tests."}]}}
        {"type":"result","subtype":"success","is_error":false,"result":"All 12 tests pass.","num_turns":4,"duration_ms":5200,"session_id":"s-123"}

        """
        let data = Data(lines.utf8)
        p.feed(data.prefix(30))
        XCTAssertNil(p.sessionID)
        p.feed(data.dropFirst(30))
        XCTAssertEqual(p.sessionID, "s-123")
        XCTAssertEqual(p.result, "All 12 tests pass.")
        XCTAssertEqual(p.lastText, "Looking at the tests.")
        XCTAssertEqual(p.turns, 4)
        XCTAssertEqual(p.durationMs, 5200)
        XCTAssertFalse(p.isError)

        var e = ScheduleRunner.StreamParser()
        e.feed(Data(#"{"type":"result","subtype":"error_max_turns","is_error":true}"#.utf8 + [0x0A]))
        XCTAssertTrue(e.isError)
        XCTAssertEqual(e.errorSubtype, "error_max_turns")
    }

    func testExplainsSignInErrors() {
        XCTAssertTrue(ScheduleRunner.explain("Invalid API key · Please run /login").contains("Set Up"))
        XCTAssertEqual(ScheduleRunner.explain("disk full"), "disk full")
    }

    /// A whole run against a stand-in `claude` that answers like the real one.
    func testRunEndToEndWithStandInClaude() throws {
        let fake = scratch.appendingPathComponent("claude")
        try """
        #!/bin/bash
        echo "{\\"type\\":\\"system\\",\\"subtype\\":\\"init\\",\\"session_id\\":\\"sess-9\\"}"
        echo "{\\"type\\":\\"result\\",\\"subtype\\":\\"success\\",\\"is_error\\":false,\\"result\\":\\"ran in $(pwd) with $2 as $7\\",\\"num_turns\\":2,\\"duration_ms\\":40}"
        """.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        UserDefaults.standard.set(fake.path, forKey: "claudeCLIPath")

        let folder = scratch.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var t = task(.daily(hour: 9, minute: 0), created: Date())
        t.folder = folder.path
        t.prompt = "check"
        t.permission = .edits
        try Schedules.save([t])

        let fire = Date(timeIntervalSince1970: 1_797_000_000)
        let run = try XCTUnwrap(ScheduleRunner.run("t1", fire: fire))
        XCTAssertEqual(run.status, .succeeded, run.error ?? "")
        XCTAssertEqual(run.sessionID, "sess-9")
        XCTAssertEqual(run.turns, 2)
        // Runs in the project folder, with the prompt and permission mode passed through.
        XCTAssertTrue(run.result?.hasSuffix("/project with check as acceptEdits") == true, run.result ?? "")
        XCTAssertEqual(Schedules.runs().first?.status, .succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: run.logURL.path))
        // The same slot never runs twice.
        XCTAssertNil(ScheduleRunner.run("t1", fire: fire))
    }
}
