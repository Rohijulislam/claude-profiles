import XCTest
@testable import ClaudeProfiles

final class ProfileOrderTests: XCTestCase {
    private func profile(_ slug: String) -> Profile {
        Profile(slug: slug, displayName: slug, color: .blue, note: "", typeID: nil, createdAt: nil, lastUsed: nil,
                dataDir: URL(fileURLWithPath: "/tmp/Claude-\(slug)"), isDefault: false)
    }

    func testApplyPutsPlacedFirstAndKeepsTheRest() {
        let list = ["A", "B", "C", "D"].map(profile)
        XCTAssertEqual(ProfileOrder.apply(list, order: ["C", "A", "Gone"]).map(\.id), ["C", "A", "B", "D"])
        XCTAssertEqual(ProfileOrder.apply(list, order: []).map(\.id), ["A", "B", "C", "D"])
    }

    func testMoveAndMergeIntoFilteredView() {
        XCTAssertEqual(ProfileOrder.move("D", to: "B", in: ["A", "B", "C", "D"]), ["A", "D", "B", "C"])
        XCTAssertEqual(ProfileOrder.move("A", to: "C", in: ["A", "B", "C"]), ["B", "C", "A"])
        XCTAssertEqual(ProfileOrder.move("X", to: "B", in: ["A", "B"]), ["A", "B"])
        // A "Work" filter showed B and D; dragging D before B swaps their slots only.
        XCTAssertEqual(ProfileOrder.merge(["D", "B"], into: ["A", "B", "C", "D"]), ["A", "D", "C", "B"])
    }
}

final class SettingsCopyTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ rel: String, _ text: String) throws {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testCopiesSetupButNeverSignInOrHistory() throws {
        try write("src/claude_desktop_config.json", #"{"mcpServers":{"fs":{}}}"#)
        try write("src/Cookies", "secret session")
        try write("src/Local Storage/x", "chats")
        try write("srccode/settings.json", #"{"model":"opus"}"#)
        try write("srccode/CLAUDE.md", "@RTK.md")
        try write("srccode/RTK.md", "rules")
        try write("srccode/agents/reviewer.md", "agent")
        try write("srccode/.claude.json", #"{"oauthAccount":{"emailAddress":"a@b.c"}}"#)
        try write("srccode/projects/x/1.jsonl", "{}")
        try write("dstcode/settings.json", "KEEP")   // never overwritten

        let items = SettingsCopy.items(fromData: root.appendingPathComponent("src"), fromCode: root.appendingPathComponent("srccode"),
                                       toData: root.appendingPathComponent("dst"), toCode: root.appendingPathComponent("dstcode"))
        let copied = try SettingsCopy.copy(items)
        let names = Set(copied.map { $0.destination.lastPathComponent })
        XCTAssertEqual(names, ["claude_desktop_config.json", "CLAUDE.md", "RTK.md", "agents"])
        let fm = FileManager.default
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("dst/Cookies").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("dst/Local Storage").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("dstcode/.claude.json").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("dstcode/projects").path))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("dstcode/settings.json")), "KEEP")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("dstcode/agents/reviewer.md")), "agent")
    }
}

final class SessionLinkTests: XCTestCase {
    private func session(_ id: String, terminal: Bool) -> SessionStat {
        SessionStat(id: id, profileID: "Work", title: "t", cwd: nil, start: 0, end: 0,
                    activeByDay: [:], promptsByDay: [:], tokensByDay: [:], fromTerminal: terminal)
    }

    func testLinksForDesktopAndTerminalSessions() {
        XCTAssertEqual(session("local_3b5c5714-6c25", terminal: false).continueURL?.absoluteString,
                       "claude://code/continue?session=local_3b5c5714-6c25")
        XCTAssertEqual(session("e1b52f26-2c5e-4099-856b-369526e40e4e", terminal: true).continueURL?.absoluteString,
                       "claude://resume?session=e1b52f26-2c5e-4099-856b-369526e40e4e")
        XCTAssertNil(session("local_bad id&x=1", terminal: false).continueURL, "never builds a link from odd input")
        XCTAssertNil(session("not-a-uuid", terminal: true).continueURL)
    }
}
