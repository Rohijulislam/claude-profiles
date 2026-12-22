import XCTest
@testable import ClaudeProfiles

/// Real repositories in a scratch folder, with a Git config of their own.
final class GitIdentityTests: XCTestCase {
    private var scratch: String!
    private var savedRoot: URL!
    private let saved = ["GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
    private let work = GitIdentity(id: "w", label: "Work", name: "Ann O'Brien", email: "ann@work.com")
    private let home = GitIdentity(id: "h", label: "Personal", name: "Ann", email: "ann@home.net")

    override func setUpWithError() throws {
        try XCTSkipIf(GitTool.binary == nil, "needs git")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("git identity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Git reports real paths; /var is a link to /private/var.
        scratch = try XCTUnwrap(realpath(dir.path, nil).map { p in defer { free(p) }; return String(cString: p) })
        try "[user]\n\tname = Ann\n\temail = ann@home.net\n[init]\n\tdefaultBranch = main\n".write(toFile: scratch + "/gitconfig", atomically: true, encoding: .utf8)
        setenv("GIT_CONFIG_GLOBAL", scratch + "/gitconfig", 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
        savedRoot = GitIdentityConfig.root
        GitIdentityConfig.root = URL(fileURLWithPath: scratch + "/support")
    }

    override func tearDown() {
        for (k, v) in saved { if let v { setenv(k, v, 1) } else { unsetenv(k) } }
        if let savedRoot { GitIdentityConfig.root = savedRoot }
        if let scratch { try? FileManager.default.removeItem(atPath: scratch) }
    }

    private func makeRepo(_ path: String) throws -> String {
        let p = scratch + "/" + path
        try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        XCTAssertEqual(GitTool.run(p, ["init", "-q"])?.status, 0)
        return p
    }

    @discardableResult
    private func commit(_ repo: String, _ extra: [String] = []) -> ShellResult {
        GitTool.run(repo, ["commit", "-q", "--allow-empty", "-m", "x"] + extra)!
    }

    private func config(_ identities: [GitIdentity], stop: Bool = false) -> GitIdentityConfig {
        var c = GitIdentityConfig()
        c.identities = identities
        c.stopCommits = stop
        return c
    }

    private func covering(_ i: GitIdentity, _ folders: String...) -> GitIdentity {
        var i = i
        i.folders = folders
        return i
    }

    // MARK: Rules

    func testTheClosestFolderWinsAndNamesMustMatchWhole() {
        let c = config([covering(work, "/x/work"), covering(home, "/x/work/mine/")])
        XCTAssertEqual(c.identity(for: "/x/work/api")?.id, "w")
        XCTAssertEqual(c.identity(for: "/x/work/mine/blog")?.id, "h")
        XCTAssertEqual(c.identity(for: "/x/work")?.id, "w")
        XCTAssertNil(c.identity(for: "/x/workshop"))
    }

    func testAssigningOneProject() {
        var c = config([covering(work, "/x/work"), home])
        c.ignore("/x/work/blog")
        c.assign("/x/work/blog", to: home)
        XCTAssertFalse(c.isIgnored("/x/work/blog"))
        XCTAssertEqual(c.identity(for: "/x/work/blog")?.id, "h")
        c.assign("/x/work/blog", to: work)
        XCTAssertEqual(c.identities.map(\.folders), [["/x/work"], []], "the folder around it already says Work")
    }

    func testIdentityProblemsAndLabels() {
        XCTAssertNil(work.problem)
        for bad in ["", "ann", "ann@", "@x.com", "a b@x.com", "a@b@c", "ann@x.com>\n"] {
            var i = work; i.email = bad
            XCTAssertNotNil(i.problem, bad)
        }
        XCTAssertEqual(GitIdentity.label(for: "a@gmail.com"), "Personal")
        XCTAssertEqual(GitIdentity.label(for: "a@acme.com"), "Acme")
    }

    func testConfigRoundTripAndBrokenFileIsKept() throws {
        let c = config([covering(work, "/x")], stop: true)
        try c.save()
        XCTAssertEqual(GitIdentityConfig.load(), c)
        try "{broken".write(to: GitIdentityConfig.file, atomically: true, encoding: .utf8)
        XCTAssertEqual(GitIdentityConfig.load(), GitIdentityConfig())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: GitIdentityConfig.root.path).contains { $0.hasPrefix("git-identities-unreadable-") })
    }

    // MARK: Checking

    func testScanFindsWrongFixesItAndLeavesTheGlobalConfigAlone() throws {
        let api = try makeRepo("work/team/api"), blog = try makeRepo("blog")
        let global = try String(contentsOfFile: scratch + "/gitconfig", encoding: .utf8)
        let c = config([covering(work, scratch + "/work"), covering(home, blog)])
        let r = GitGuard.scan(c, folders: [])
        XCTAssertEqual(r.repos.map(\.name), ["api", "blog"])
        XCTAssertEqual(r.repos.map(\.state), [.wrong, .matches])
        XCTAssertEqual(r.repos[0].email, "ann@home.net")
        XCTAssertEqual(r.repos[0].hook, .none, "only looking")

        try GitGuard.fix(api, as: work)
        XCTAssertEqual(GitGuard.scan(c, folders: []).repos.map(\.state), [.matches, .matches])
        XCTAssertEqual(GitGuard.author(in: api)?.name, "Ann O'Brien")
        XCTAssertEqual(try String(contentsOfFile: scratch + "/gitconfig", encoding: .utf8), global)
    }

    func testFixSaysSoWhenAuthorEmailOverridesIt() throws {
        let api = try makeRepo("api")
        _ = GitTool.run(api, ["config", "author.email", "other@x.com"])
        XCTAssertThrowsError(try GitGuard.fix(api, as: work)) { XCTAssertTrue($0.localizedDescription.contains("author.email")) }
    }

    func testSubfoldersAndWorktreesCountOnceAsTheirProject() throws {
        let api = try makeRepo("api")
        commit(api)
        XCTAssertEqual(GitTool.run(api, ["worktree", "add", "-q", scratch + "/elsewhere"])?.status, 0)
        try FileManager.default.createDirectory(atPath: api + "/src", withIntermediateDirectories: true)
        let r = GitGuard.scan(config([]), folders: [api + "/src", scratch + "/elsewhere", api, scratch, scratch + "/missing"])
        XCTAssertEqual(r.repos.map(\.path), [api])
        XCTAssertEqual(r.repos[0].state, .uncovered)
    }

    func testNoEmailAndUnusualEmail() throws {
        let api = try makeRepo("api")
        for _ in 0..<3 { commit(api, ["--author=Ann <ann@work.com>"]) }
        let c = config([work])
        XCTAssertEqual(GitGuard.scan(c, folders: [api]).repos[0].state, .unusual("ann@work.com"))
        XCTAssertNil(GitGuard.usual(["bob@x.com", "bob@x.com", "bob@x.com"], instead: "ann@home.net", mine: ["ann@home.net"]), "a teammate isn't you")
        try "".write(toFile: scratch + "/gitconfig", atomically: true, encoding: .utf8)
        XCTAssertEqual(GitGuard.scan(c, folders: [api]).repos[0].state, .unset)
    }

    // MARK: Stopping commits

    func testTheHookStopsAWrongCommitAndLetsARightOneThrough() throws {
        let api = try makeRepo("api")
        var c = config([covering(work, api)], stop: true)
        let r = GitGuard.scan(c, folders: [])
        XCTAssertEqual(r.repos[0].hook, .installed)
        XCTAssertEqual(r.hooked, [api])

        let stopped = commit(api)
        XCTAssertNotEqual(stopped.status, 0)
        XCTAssertTrue(stopped.err.contains("Work <ann@work.com>") && stopped.err.contains("by  ann@home.net"), stopped.err)
        XCTAssertEqual(commit(api, ["--no-verify"]).status, 0, "meant it")

        // The command it prints works as printed, apostrophe and all.
        let fix = try XCTUnwrap(stopped.err.split(separator: "\n").first { $0.contains("To fix it:") }?.components(separatedBy: "To fix it:").last)
        XCTAssertEqual(try shell("/bin/sh", ["-c", "cd \(ClaudeCLI.quote(api)) && \(fix)"]).status, 0)
        XCTAssertEqual(GitGuard.author(in: api)?.name, "Ann O'Brien")
        XCTAssertEqual(commit(api).status, 0)
        // Case doesn't matter in an address here.
        _ = GitTool.run(api, ["config", "user.email", "Ann@Work.com"])
        XCTAssertEqual(commit(api).status, 0)

        // Changing the identity updates it; turning it off removes it.
        c.identities[0].email = "ann@new.com"
        _ = GitGuard.scan(c, folders: [])
        XCTAssertNotEqual(commit(api).status, 0)
        c.stopCommits = false
        c.hooked = r.hooked
        c.identities = []
        XCTAssertEqual(GitGuard.scan(c, folders: []).repos[0].hook, .none)
        XCTAssertFalse(FileManager.default.fileExists(atPath: api + "/.git/hooks/pre-commit"))
        XCTAssertEqual(commit(api).status, 0)
    }

    func testHooksThatArentOursAreLeftAlone() throws {
        let own = try makeRepo("own"), husky = try makeRepo("husky"), linked = try makeRepo("linked")
        let script = "#!/bin/sh\nexit 0\n"
        try FileManager.default.createDirectory(atPath: own + "/.git/hooks", withIntermediateDirectories: true)
        try script.write(toFile: own + "/.git/hooks/pre-commit", atomically: true, encoding: .utf8)
        _ = GitTool.run(husky, ["config", "core.hooksPath", ".husky"])
        try? FileManager.default.createDirectory(atPath: linked + "/.git/hooks", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: linked + "/.git/hooks/pre-commit", withDestinationPath: scratch + "/gone")
        let r = GitGuard.scan(config([covering(work, scratch)], stop: true), folders: [])
        XCTAssertEqual(r.repos.map(\.hook), [.own, .own, .own])
        XCTAssertEqual(r.hooked, [])
        XCTAssertEqual(try String(contentsOfFile: own + "/.git/hooks/pre-commit", encoding: .utf8), script)
        XCTAssertFalse(FileManager.default.fileExists(atPath: husky + "/.husky"))
        _ = GitGuard.scan(config([]), folders: [own])
        XCTAssertEqual(try String(contentsOfFile: own + "/.git/hooks/pre-commit", encoding: .utf8), script)
    }
}
