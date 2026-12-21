import XCTest
@testable import ClaudeProfiles

/// Every way of opening a profile has to agree on where Claude Code keeps
/// its sessions, and the main Claude.app has to stay Default's.
final class LaunchConsistencyTests: XCTestCase {
    private func profile(_ slug: String, home: ClaudeCodeHome = .shared, isDefault: Bool = false) -> Profile {
        Profile(slug: slug, displayName: slug.isEmpty ? "Default" : slug, color: .blue, note: "", typeID: nil,
                createdAt: nil, lastUsed: nil,
                dataDir: URL(fileURLWithPath: "/Users/me/Library/Application Support/Claude" + (slug.isEmpty ? "" : "-\(slug)")),
                isDefault: isDefault, claudeCode: home)
    }

    func testOnlySeparateProfilesGetTheirOwnConfigFolder() {
        XCTAssertNil(profile("Work").claudeConfigDir)
        XCTAssertEqual(profile("Work", home: .separate).claudeConfigDir, Paths.configDir("Work"))
        XCTAssertNil(profile("", home: .separate, isDefault: true).claudeConfigDir)
        XCTAssertEqual(Paths.claudeCodeDir(profile("Work")).path, Paths.home.appendingPathComponent(".claude").path)
        XCTAssertEqual(Paths.claudeCodeDir(profile("Work", home: .separate)), Paths.configDir("Work"))
    }

    func testDetectsWhereExistingSessionsLive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("projects-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertFalse(ProfileService.hasSessions(in: root))   // no folder at all
        let project = root.appendingPathComponent("-Users-me-app", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        XCTAssertFalse(ProfileService.hasSessions(in: root))   // empty project folder
        try Data().write(to: project.appendingPathComponent("abc.jsonl"))
        XCTAssertTrue(ProfileService.hasSessions(in: root))
    }

    func testAnExplicitSettingWins() {
        var meta = ProfileMeta()
        meta.claudeCode = "separate"
        XCTAssertEqual(ProfileService.claudeCodeHome("NoSuchProfile-\(UUID().uuidString.prefix(6))", meta), .separate)
        meta.claudeCode = "shared"
        XCTAssertEqual(ProfileService.claudeCodeHome("NoSuchProfile", meta), .shared)
        // Unset, with no sessions of its own: shared, like a Terminal launch.
        XCTAssertEqual(ProfileService.claudeCodeHome("NoSuchProfile-\(UUID().uuidString.prefix(6))", ProfileMeta()), .shared)
    }

    func testSettingRoundTripsThroughTheMarker() throws {
        var meta = ProfileMeta()
        meta.displayName = "Work"
        meta.claudeCode = ClaudeCodeHome.shared.rawValue
        let data = try JSONEncoder().encode(meta)
        XCTAssertTrue(String(data: data, encoding: .utf8)!.contains("\"claudeCode\":\"shared\""))
        XCTAssertEqual(try JSONDecoder().decode(ProfileMeta.self, from: data), meta)
        // Markers written before the setting existed still read.
        XCTAssertNil(try JSONDecoder().decode(ProfileMeta.self, from: Data(#"{"displayName":"Work"}"#.utf8)).claudeCode)
    }

    func testSharedProfileCopiesDesktopSettingsOnly() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let srcData = tmp.appendingPathComponent("src"), srcCode = tmp.appendingPathComponent("code")
        try FileManager.default.createDirectory(at: srcData, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcCode, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: srcData.appendingPathComponent("claude_desktop_config.json"))
        try Data("{}".utf8).write(to: srcCode.appendingPathComponent("settings.json"))
        let dest = tmp.appendingPathComponent("dest")
        let shared = SettingsCopy.items(fromData: srcData, fromCode: srcCode, toData: dest, toCode: nil)
        XCTAssertEqual(shared.map(\.label), ["MCP servers & preferences"])
        let same = SettingsCopy.items(fromData: srcData, fromCode: srcCode, toData: dest, toCode: srcCode)
        XCTAssertEqual(same.count, 1)
        let separate = SettingsCopy.items(fromData: srcData, fromCode: srcCode, toData: dest, toCode: tmp.appendingPathComponent("own"))
        XCTAssertEqual(separate.count, 2)
    }

    func testProfileOpenedInsideMainClaudeAppIsFlagged() {
        let work = profile("Work"), main = profile("", isDefault: true)
        let mainApp = "/Applications/Claude.app"
        // `open -n /Applications/Claude.app --args --user-data-dir=…/Claude-Work`
        let hosted = ClaudeProcess(pid: 10, bundlePath: mainApp, userDataDir: work.dataDir.path)
        var snap = ProcessScanner.snapshot(of: [hosted], for: [main, work], mainApp: mainApp)
        XCTAssertEqual(snap.pids[work.id], 10)
        XCTAssertNil(snap.pids[main.id], "Work must not be taken for Default")
        XCTAssertEqual(snap.inMainApp, [work.id])
        // From its own app: fine.
        let own = ClaudeProcess(pid: 11, bundlePath: Paths.clone("Work").path, userDataDir: work.dataDir.path)
        snap = ProcessScanner.snapshot(of: [own], for: [main, work], mainApp: mainApp)
        XCTAssertEqual(snap.pids[work.id], 11)
        XCTAssertTrue(snap.inMainApp.isEmpty)
        // Default itself, plain.
        let plain = ClaudeProcess(pid: 12, bundlePath: mainApp, userDataDir: nil)
        snap = ProcessScanner.snapshot(of: [plain, hosted], for: [main, work], mainApp: mainApp)
        XCTAssertEqual(snap.pids[main.id], 12)
        XCTAssertEqual(snap.pids[work.id], 10)
    }

    /// Profiles that share ~/.claude see one .claude.json, which names whichever
    /// account wrote last; the account comes from the profile's own records.
    func testAccountComesFromTheNewestSessionRecord() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("acct-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        let old = "c6aec52a-ccf1-4a7c-b43c-6c6fbf74c5e3", now = "1360f909-24e6-48b8-ba4f-8afe972988d5"
        for (account, age) in [(old, -86_400.0 * 40), (now, -60.0)] {
            let dir = data.appendingPathComponent("claude-code-sessions/\(account)/org", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("local_x.json")
            try Data("{}".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(age)], ofItemAtPath: file.path)
        }
        XCTAssertEqual(Account.accountID(of: data), now)
        XCTAssertNil(Account.accountID(of: data.appendingPathComponent("missing")))
        let p = Profile(slug: "T", displayName: "T", color: .blue, note: "", typeID: nil, createdAt: nil, lastUsed: nil,
                        dataDir: data, isDefault: false)
        let directory = [now: AccountInfo(email: "me@gmail.com", organization: nil, name: nil),
                         old: AccountInfo(email: "me@work.com", organization: nil, name: nil)]
        XCTAssertEqual(Account.info(for: p, directory: directory)?.email, "me@gmail.com")
    }
}
