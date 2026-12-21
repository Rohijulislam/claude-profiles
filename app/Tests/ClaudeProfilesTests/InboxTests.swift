import XCTest
@testable import ClaudeProfiles

final class InboxTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    private func ms(_ secondsAgo: Double) -> Double { (now.timeIntervalSince1970 - secondsAgo) * 1000 }

    private func record(_ fields: [String: Any]) -> Data {
        var d: [String: Any] = [
            "sessionId": "local_abc", "title": "Fix login", "cwd": "/Users/me/acme",
            "createdAt": ms(3600), "lastActivityAt": ms(120), "lastTurnEdgeAt": ms(120),
            "latestUserFrameAt": ms(300), "completedTurns": 3, "model": "claude-opus-5-5",
            "lastAssistantUuid": "u2", "isArchived": false,
        ]
        for (k, v) in fields { d[k] = v }
        return try! JSONSerialization.data(withJSONObject: d)
    }

    private func parse(_ fields: [String: Any]) -> AgentSession? {
        AgentInbox.parse(record(fields), profileID: "Work", now: now)
    }

    func testTurnInProgressIsWorking() {
        let s = parse(["latestUserFrameAt": ms(40), "lastTurnEdgeAt": ms(600), "lastActivityAt": ms(5)])!
        XCTAssertEqual(s.state, .working)
        XCTAssertEqual(s.turnStarted?.timeIntervalSince1970 ?? 0, now.timeIntervalSince1970 - 40, accuracy: 0.01)
        XCTAssertNil(s.detail)
    }

    func testAbandonedTurnIsNotWorkingForever() {
        let s = parse(["latestUserFrameAt": ms(7200), "lastTurnEdgeAt": ms(9000), "lastActivityAt": ms(7000)])!
        XCTAssertEqual(s.state, .done)
    }

    func testBlockedSummaryNeedsYouWithTheQuestion() {
        let s = parse(["postTurnSummary": ["status_category": "blocked", "status_detail": "paused",
                                           "needs_action": "Should I fix that overlap?", "summarizes_uuid": "u2"]])!
        XCTAssertEqual(s.state, .needsYou)
        XCTAssertEqual(s.detail, "Should I fix that overlap?")
        XCTAssertTrue(s.summarized)
        XCTAssertEqual(s.folderName, "acme")
        XCTAssertEqual(s.modelName, "Opus 5.5")
        XCTAssertEqual(s.continueURL.absoluteString, "claude://code/continue?session=local_abc")
    }

    func testReviewReady() {
        let s = parse(["postTurnSummary": ["status_category": "review_ready", "status_detail": "PR is up", "summarizes_uuid": "u2"]])!
        XCTAssertEqual(s.state, .review)
        XCTAssertEqual(s.detail, "PR is up")
    }

    func testSummaryOfAnOlderTurnIsIgnored() {
        let s = parse(["postTurnSummary": ["status_category": "blocked", "needs_action": "old question", "summarizes_uuid": "u1"],
                       "turnWrapUp": ["description": "Shipped the fix."]])!
        XCTAssertEqual(s.state, .done)
        XCTAssertEqual(s.detail, "Shipped the fix.")
        XCTAssertFalse(s.summarized)
    }

    func testSkipsArchivedAndNonDesktopRecords() {
        XCTAssertNil(parse(["isArchived": true]))
        XCTAssertNil(parse(["sessionId": "abc"]))
        XCTAssertNil(AgentInbox.parse(Data("[]".utf8), profileID: "Work", now: now))
    }

    func testSeenAfterFocusingFinishedTurn() {
        XCTAssertTrue(parse(["lastFocusedAt": ms(60)])!.seen)
        XCTAssertFalse(parse(["lastFocusedAt": ms(900)])!.seen)
    }

    func testTurnKeyChangesWithEachTurn() {
        let a = parse([:])!, b = parse(["lastTurnEdgeAt": ms(10), "lastActivityAt": ms(10)])!
        XCTAssertNotEqual(a.turnKey, b.turnKey)
        XCTAssertEqual(a.turnKey, parse([:])!.turnKey)
    }

    func testChangesReportFinishedTurns() {
        let working = parse(["latestUserFrameAt": ms(200), "lastTurnEdgeAt": ms(900), "lastActivityAt": ms(5)])!
        let blocked = AgentInbox.parse(record(["latestUserFrameAt": ms(200), "lastTurnEdgeAt": ms(20),
                                               "postTurnSummary": ["status_category": "blocked", "needs_action": "Which DB?", "summarizes_uuid": "u2"]]),
                                       profileID: "Work", now: now)!
        let changes = AgentInbox.changes(from: [working], to: [blocked])
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.session.state, .needsYou)
        XCTAssertEqual(changes.first?.took ?? 0, 180, accuracy: 0.01)
        // Nothing to report when it was already done, or is still working.
        XCTAssertTrue(AgentInbox.changes(from: [blocked], to: [blocked]).isEmpty)
        XCTAssertTrue(AgentInbox.changes(from: [working], to: [working]).isEmpty)
        XCTAssertTrue(AgentInbox.changes(from: [], to: [blocked]).isEmpty)
    }

    func testScannerReadsProfilesAndPicksUpChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("claude-code-sessions/acct/org", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let profile = Profile(slug: "Work", displayName: "Work", color: .blue, note: "", typeID: nil, createdAt: nil,
                              lastUsed: nil, dataDir: root, isDefault: false)
        let file = dir.appendingPathComponent("local_abc.json")
        let real = Date()
        func write(_ fields: [String: Any], modified: Date) throws {
            var d: [String: Any] = ["sessionId": "local_abc", "title": "Fix login",
                                    "lastActivityAt": real.timeIntervalSince1970 * 1000 - 5000,
                                    "lastTurnEdgeAt": real.timeIntervalSince1970 * 1000 - 5000]
            for (k, v) in fields { d[k] = v }
            try JSONSerialization.data(withJSONObject: d).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        }
        try write([:], modified: real.addingTimeInterval(-10))
        try Data("not json".utf8).write(to: dir.appendingPathComponent("local_bad.json"))
        let scanner = AgentInbox.Scanner()
        var found = scanner.scan([profile], now: real)
        XCTAssertEqual(found.map(\.id), ["local_abc"])
        XCTAssertEqual(found.first?.profileID, "Work")
        XCTAssertEqual(found.first?.state, .done)

        try write(["title": "Fix login v2"], modified: real.addingTimeInterval(-2))
        found = scanner.scan([profile], now: real)
        XCTAssertEqual(found.first?.title, "Fix login v2")

        // Older than the window: left out.
        try write([:], modified: real.addingTimeInterval(-5 * 86_400))
        XCTAssertTrue(scanner.scan([profile], now: real).isEmpty)
    }

    // MARK: Ask Anywhere links

    func testChatLinkCarriesOnlyThePrompt() {
        let url = AskLink.url(mode: .chat, prompt: "  C++ & Swift: 1+1=2?\nThanks  ", folder: "/tmp/x")
        XCTAssertTrue(url.absoluteString.hasPrefix("claude://claude.ai/new?q="))
        XCTAssertFalse(url.absoluteString.contains("folder"))
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        XCTAssertEqual(q, "C++ & Swift: 1+1=2?\nThanks")
        // "+" must be encoded, or the web side reads it as a space.
        XCTAssertFalse(url.absoluteString.dropFirst("claude://claude.ai/new?q=".count).contains("+"))
    }

    func testEmptyChatIsAPlainNewChat() {
        XCTAssertEqual(AskLink.url(mode: .chat, prompt: "  ", folder: nil), ProfileStore.ClaudeAction.newChat.url)
    }

    func testCodeAndCoworkLinksCarryTheFolder() {
        let code = AskLink.url(mode: .code, prompt: "Add tests", folder: "/Users/me/My App")
        let items = URLComponents(url: code, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(code.host, "code")
        XCTAssertEqual(code.path, "/new")
        XCTAssertEqual(items.first { $0.name == "q" }?.value, "Add tests")
        XCTAssertEqual(items.first { $0.name == "folder" }?.value, "/Users/me/My App")
        XCTAssertEqual(AskLink.url(mode: .cowork, prompt: "", folder: "/tmp").absoluteString, "claude://cowork/new?folder=%2Ftmp")
        XCTAssertEqual(AskLink.url(mode: .code, prompt: "", folder: nil).absoluteString, "claude://code/new")
    }

    func testPromptIsCappedToWhatClaudeKeeps() {
        let url = AskLink.url(mode: .chat, prompt: String(repeating: "a", count: 20_000), folder: nil)
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        XCTAssertEqual(q?.count, AskLink.maxPrompt)
    }
}
