import XCTest
@testable import ClaudeProfiles

/// Real commits in scratch repositories. The secrets are made up and put
/// together here, so that this file doesn't hold any.
final class SecretGuardTests: XCTestCase {
    private var repo: String!
    private let saved = ["GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM"].map { ($0, ProcessInfo.processInfo.environment[$0]) }

    private static let mixed = "q7Zp2LmX9vRt4KsW8nBd3HfG6jYc1TaE5uQoViPe0rUxNyMzSgDkFhJb"
    private static let hex = "9f2c4e7a1b8d3f605c7e9a2b4d6f8013"
    private func key(_ prefix: String, _ n: Int) -> String { prefix + Self.mixed.prefix(n) }

    override func setUpWithError() throws {
        try XCTSkipIf(GitTool.binary == nil, "needs git")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("secret guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        repo = try XCTUnwrap(realpath(dir.path, nil).map { p in defer { free(p) }; return String(cString: p) })
        try "[user]\n\tname = Ann\n\temail = ann@home.net\n[init]\n\tdefaultBranch = main\n".write(toFile: repo + "-config", atomically: true, encoding: .utf8)
        setenv("GIT_CONFIG_GLOBAL", repo + "-config", 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
        git("init", "-q")
    }

    override func tearDown() {
        for (k, v) in saved { if let v { setenv(k, v, 1) } else { unsetenv(k) } }
        for p in [repo, repo.map { $0 + "-config" }] { if let p { try? FileManager.default.removeItem(atPath: p) } }
    }

    @discardableResult
    private func git(_ args: String...) -> ShellResult { GitTool.run(repo, args)! }

    private func write(_ path: String, _ text: String) throws {
        let url = URL(fileURLWithPath: repo + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        git("add", "-f", "--", path)
    }

    /// What's said about one staged file holding `text`.
    private func found(_ text: String, in path: String = "src/config.ts") throws -> String? {
        try write(path, text)
        defer { git("rm", "-q", "-f", "--cached", "--", path) }
        return try SecretGuard.check(repo, .staged)
    }

    // MARK: What counts

    func testKnownKeysAreFoundAndNeverRepeated() throws {
        let h = Self.hex
        let keys: [(String, String)] = [
            ("Anthropic API key", key("sk-ant-" + "api03-", 40)), ("OpenAI API key", key("sk-" + "proj-", 40)),
            ("OpenRouter API key", "sk-or-" + "v1-" + h + h), ("AWS access key", "AKI" + "AQ7ZP2LMX5VRT4KSW"),
            ("GitHub token", key("gh" + "p_", 36)), ("GitHub token", key("github" + "_pat_", 54)), ("GitLab token", key("gl" + "pat-", 20)),
            ("Slack token", key("xox" + "b-", 30)), ("Slack webhook", key("https://hooks.slack" + ".com/services/T0AB12CD3/B0AB12CD3/", 24)),
            ("Stripe live key", key("sk_" + "live_", 24)), ("Google API key", key("AI" + "za", 35)), ("npm token", key("np" + "m_", 36)),
            ("SendGrid API key", key(key("S" + "G.", 22) + ".", 43)), ("Supabase secret key", key("sb_" + "secret_", 24)),
            ("Telegram bot token", key("123498765" + ":AA", 33)),
        ]
        for (kind, k) in keys {
            let said = try XCTUnwrap(try found("// one\nconst x = \"\(k)\"\n"), kind)
            XCTAssertTrue(said.contains("  src/config.ts:2  \(kind)\n"), "\(kind): \(said)")
            XCTAssertFalse(said.contains(k.suffix(12)), "the secret itself must not be shown")
        }
        // Known shapes count in tests too; inside a longer word they don't.
        XCTAssertNotNil(try found(keys[4].1, in: "tests/a.py"))
        XCTAssertNil(try found("x" + keys[4].1))
    }

    func testPrivateKeysNeedAKeyInThem() throws {
        let begin = "-----BEGIN " + "RSA PRIVATE KEY-----", body = String((Self.mixed + Self.mixed).prefix(64))
        XCTAssertTrue(try XCTUnwrap(try found("\n\(begin)\n\(body)\n", in: "deploy.txt")).contains("deploy.txt:2  private key"))
        XCTAssertTrue(try XCTUnwrap(try found("{\"private_key\": \"\(begin)\\n\(body)\\n\"}", in: "account.json")).contains("account.json:1  private key"))
        XCTAssertNil(try found("if text.contains(\"\(begin)\") {\n  return .pem\n}\n"))
        XCTAssertNil(try found("-----BEGIN " + "PUBLIC KEY-----\n\(body)\n"))
    }

    func testValuesNamedLikeSecrets() throws {
        let m = Self.mixed, h = Self.hex
        for (text, path) in [
            ("let apiKey: String = \"\(m.prefix(24))\"", "a.swift"), ("{ \"client_secret\": \"\(h)\" }", "a.json"),
            ("AUTH_TOKEN = '\(h)'", "a.py"), ("api_key: \(m.prefix(24))", "config.yml"), ("DB_PASSWORD=Gr4nite!Fox", "prod.env"),
            ("password = \"Gr4nite!Fox\"", "a.rb"), ("DATABASE_URL=\"postgres://app:Gr4nite!Fox@db.acme.com/app\"", "a.sh"),
        ] { XCTAssertNotNil(try found(text + "\n", in: path), text) }

        for (text, path) in [
            ("const token = process.env.API_TOKEN", "a.ts"), ("apiKey: \"your-api-key-goes-here-123\"", "a.ts"), ("password = \"password123\"", "a.py"),
            ("api_key: ${API_KEY_2024_PRODUCTION}", "a.yml"), ("token = \"\(h.prefix(8))\"", "a.py"), ("let key = \"\(h)\"", "a.swift"),
            ("secretKey: config.secretKeyFromVault2024", "a.ts"), ("password: \"Gr4nite!Fox\"", "tests/login.ts"), ("\"token\": \"\(h)\"", "package-lock.json"),
            ("postgres://postgres:Gr4nite!Fox@localhost:5432/app", "a.sh"), ("postgres://app:${DB_PASS}@db.acme.com/app", "a.sh"),
            ("https://acme.com:8080/@scope/pkg", "a.md"), ("tokenPath = \"/etc/app/tokens/service-2024-01\"", "a.py"),
            ("password = \"%{password_from_2024}\"", "a.rb"), ("apiKey = \"\(m.prefix(24))\" // secret-ok", "a.swift"),
        ] { XCTAssertNil(try found(text + "\n", in: path), text) }
    }

    func testEnvironmentFiles() throws {
        for f in [".env", "api/.env.production", "id_ed25519", "app/release.keystore"] {
            XCTAssertNotNil(try found("PORT=3000\n", in: f), f)
        }
        for f in [".env.example", ".env.sample", "environment.ts", "id_ed25519.pub", "debug.keystore"] {
            XCTAssertNil(try found("PORT=3000\n", in: f), f)
        }
    }

    // MARK: What is looked at

    func testOnlyAddedLinesCountWhateverTheDiffSettings() throws {
        let k = key("gh" + "p_", 36)
        for (name, value) in [("diff.noprefix", "true"), ("diff.mnemonicPrefix", "true"), ("color.ui", "always"), ("diff.external", "/usr/bin/true"),
                              ("diff.interHunkContext", "9"), ("diff.context", "9"), ("diff.renames", "copies")] { git("config", name, value) }
        try write("a b/é \"q\".txt", "1\n2\n3\n4\n\(k)\n")
        git("commit", "-qm", "already there")
        XCTAssertNil(try SecretGuard.check(repo, .staged))
        XCTAssertNotNil(try SecretGuard.check(repo, .everything), "but it is in Git")
        // Taking it out is fine, and so is a change beside it.
        try write("a b/é \"q\".txt", "1\n2\n3 changed\n4\n\(k)\n")
        XCTAssertNil(try SecretGuard.check(repo, .staged))
        // Content that looks like a diff's own headers doesn't confuse it.
        try write("notes.txt", "++ b/other.txt\n@@ -1 +1 @@\n\n\(k)")
        XCTAssertTrue(try XCTUnwrap(try SecretGuard.check(repo, .staged)).contains("  notes.txt:4  GitHub token"))
    }

    func testAllowingAFileWithTheCommandItPrints() throws {
        try write("it's/app.json", "{\"k\": \"\(key("AI" + "za", 35))\"}")
        try write(".env", "PORT=1\n")
        var said = try XCTUnwrap(try SecretGuard.check(repo, .staged))
        func run(_ line: String) throws { XCTAssertEqual(try shell("/bin/sh", ["-c", "cd \(ClaudeCLI.quote(repo)) && \(line)"]).status, 0, line) }

        XCTAssertFalse(said.contains("allow '.env'"), "points at the likelier false alarm")

        // The way out for a file: still on disk, out of Git, ignored.
        try run(try XCTUnwrap(said.components(separatedBy: "Keep the file out of Git:").last?.split(separator: "\n").first.map(String.init)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: repo + "/.env"))
        XCTAssertEqual(git("check-ignore", ".env").status, 0)
        said = try XCTUnwrap(try SecretGuard.check(repo, .staged))
        XCTAssertFalse(said.contains(".env"), said)

        try run(try XCTUnwrap(said.split(separator: "\n").last.map(String.init)))
        XCTAssertNil(try SecretGuard.check(repo, .staged))
        XCTAssertEqual(SecretGuard.allowed(in: repo), ["it's/app.json"])
        try SecretGuard.disallow("it's/app.json", in: repo)
        XCTAssertEqual(SecretGuard.allowed(in: repo), [])
        XCTAssertNotNil(try SecretGuard.check(repo, .staged))
        git("config", "--add", SecretGuard.allowKey, "it's/")
        XCTAssertNil(try SecretGuard.check(repo, .staged), "a whole folder")

        try write("b/.env", "PORT=1\n")
        try run(try XCTUnwrap(try SecretGuard.check(repo, .staged)?.split(separator: "\n").last.map(String.init)))
        XCTAssertNil(try SecretGuard.check(repo, .staged))
    }

    // MARK: The hook

    func testTheHookStopsSecretsAndReportsBothProblemsAtOnce() throws {
        let work = GitIdentity(id: "w", label: "Work", name: "Ann", email: "ann@work.com", folders: [repo])
        var c = GitIdentityConfig()
        c.stopSecrets = true
        XCTAssertEqual(GitGuard.scan(c, folders: [repo]).repos.map(\.hook), [.installed], "no identity needed")
        try write("a.txt", "hello\n")
        XCTAssertEqual(git("commit", "-qm", "fine").err, "")

        try write("a.txt", "hello\n\(key("gh" + "p_", 36))\n")
        let stopped = git("commit", "-qm", "x")
        XCTAssertNotEqual(stopped.status, 0)
        XCTAssertTrue(stopped.err.contains("Commit stopped by Claude Profiles") && stopped.err.contains("a.txt:2  GitHub token"), stopped.err)

        c.identities = [work]
        c.stopCommits = true
        _ = GitGuard.scan(c, folders: [])
        let both = git("commit", "-qm", "x").err
        XCTAssertTrue(both.contains("wrong Git identity") && both.contains("GitHub token"), both)
        c.stopSecrets = false
        _ = GitGuard.scan(c, folders: [])
        XCTAssertFalse(git("commit", "-qm", "x").err.contains("GitHub token"))
        XCTAssertEqual(git("commit", "-qm", "meant it", "--no-verify").status, 0)

        c.stopCommits = false
        XCTAssertEqual(GitGuard.scan(c, folders: []).repos.map(\.hook), [.none])
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo + "/.git/hooks/pre-commit"))
    }

    func testAMergeAndTheEarlierHook() throws {
        // What 150cbdc wrote is still ours to update.
        try FileManager.default.createDirectory(atPath: repo + "/.git/hooks", withIntermediateDirectories: true)
        try "#!/bin/sh\n# Added by Claude Profiles (Git Identity). Safe to delete.\nexit 1\n".write(toFile: repo + "/.git/hooks/pre-commit", atomically: true, encoding: .utf8)
        XCTAssertEqual(GitHook.sync(repo, identity: nil, secrets: true), .installed)

        try write("a.txt", "1\n"); git("commit", "-qm", "1")
        git("checkout", "-qb", "theirs")
        try write("a.txt", "2\n"); try write("k.txt", key("gh" + "p_", 36)); git("commit", "-qnm", "2")
        git("checkout", "-q", "main")
        try write("a.txt", "3\n"); git("commit", "-qm", "3")
        XCTAssertNotEqual(git("merge", "theirs").status, 0, "a conflict")
        try write("a.txt", "4\n")
        let r = git("commit", "-qm", "merged")
        XCTAssertEqual(r.status, 0, r.err)
    }

    func testABigCommitIsStillQuick() throws {
        let line = "    const value = items.map(item => item.price * item.quantity).reduce((a, b) => a + b, 0); // 1234\n"
        for i in 0..<10 { try write("src/f\(i).js", String(repeating: line, count: 10_000)) }
        try write("bundle.js", String(repeating: String(line.dropLast()), count: 10_000))
        let start = Date()
        XCTAssertNil(try SecretGuard.check(repo, .staged))
        let took = Date().timeIntervalSince(start)
        print("100,000 lines in \(took) s")
        XCTAssertLessThan(took, 10)
    }
}
