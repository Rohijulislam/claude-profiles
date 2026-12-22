import Foundation

// Git identities: which name and email each project should commit with.
//
// An identity ("Work", you@company.com) covers folders. Every repository in
// one should commit as it; the closest folder wins, so a single project can
// differ from the folder around it. Repositories come from Claude Code's
// session folders and from the identities' own folders.
//
// Checking only reads. Two things write, both only when asked: Fix sets
// user.name and user.email in that repository's own config, and "Stop wrong
// commits" and "Stop secrets" (see SecretGuard) add a pre-commit hook to
// repositories that have no hooks of their own. ~/.gitconfig is never changed.

struct GitIdentity: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    /// "Work", "Personal".
    var label: String
    var name: String
    var email: String
    var folders: [String] = []
    var color = ProfileColor.blue.rawValue

    var profileColor: ProfileColor { ProfileColor.named(color) }

    func matches(_ other: String) -> Bool { email.caseInsensitiveCompare(other) == .orderedSame }

    /// What's wrong with it, or nil. Git drops < > and line breaks from an
    /// identity without saying so.
    var problem: String? {
        let bad = CharacterSet(charactersIn: "<>").union(.newlines).union(.controlCharacters)
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Add the name for your commits." }
        if name.rangeOfCharacter(from: bad) != nil { return "The name can't contain < or >." }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        if parts.count != 2 || parts.contains(where: \.isEmpty) || email.rangeOfCharacter(from: bad.union(.whitespaces)) != nil {
            return "Enter the email for your commits."
        }
        return nil
    }

    /// "Personal" for a mailbox provider, else the company in the address.
    static func label(for email: String) -> String {
        let domain = email.split(separator: "@").last.map { $0.lowercased() } ?? ""
        let personal = ["gmail.com", "googlemail.com", "icloud.com", "me.com", "mac.com", "outlook.com", "hotmail.com", "live.com",
                        "yahoo.com", "proton.me", "protonmail.com", "fastmail.com", "hey.com", "users.noreply.github.com"]
        if domain.isEmpty || personal.contains(domain) { return "Personal" }
        return (domain.split(separator: ".").first.map(String.init) ?? domain).capitalized
    }
}

struct GitIdentityConfig: Codable, Equatable {
    /// Nothing is read until this is turned on: looking into Documents makes
    /// macOS ask, and that should follow from something you did.
    var enabled = false
    var identities: [GitIdentity] = []
    /// Repositories not to check.
    var ignored: [String] = []
    var stopCommits = false
    /// In every checked repository, whether or not an identity covers it.
    var stopSecrets = false
    /// Repositories holding our hook, so it can be taken out again.
    var hooked: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        identities = try c.decodeIfPresent([GitIdentity].self, forKey: .identities) ?? []
        ignored = try c.decodeIfPresent([String].self, forKey: .ignored) ?? []
        stopCommits = try c.decodeIfPresent(Bool.self, forKey: .stopCommits) ?? false
        stopSecrets = try c.decodeIfPresent(Bool.self, forKey: .stopSecrets) ?? false
        hooked = try c.decodeIfPresent([String].self, forKey: .hooked) ?? []
    }

    /// The identity whose folder is closest around `path`.
    func identity(for path: String) -> GitIdentity? {
        let path = Self.canonical(path)
        var best: (GitIdentity, Int)?
        for i in identities {
            for f in i.folders.map(Self.canonical) where path == f || path.hasPrefix(f + "/") {
                if f.count > (best?.1 ?? 0) { best = (i, f.count) }
            }
        }
        return best?.0
    }

    func isIgnored(_ path: String) -> Bool { ignored.contains { Self.canonical($0) == Self.canonical(path) } }

    /// Puts one repository under `identity`, or (nil) under whatever covers
    /// the folder it's in.
    mutating func assign(_ path: String, to identity: GitIdentity?) {
        let key = Self.canonical(path)
        ignored.removeAll { Self.canonical($0) == key }
        for i in identities.indices { identities[i].folders.removeAll { Self.canonical($0) == key } }
        guard let identity, self.identity(for: path)?.id != identity.id,
              let i = identities.firstIndex(where: { $0.id == identity.id }) else { return }
        identities[i].folders.append(path)
    }

    mutating func ignore(_ path: String) {
        if !isIgnored(path) { ignored.append(path) }
    }

    static func canonical(_ path: String) -> String {
        Paths.normalized(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
    }

    // MARK: File

    /// Tests point this at a scratch folder.
    static var root: URL = Paths.toolDir
    static var file: URL { root.appendingPathComponent("git-identities.json") }

    /// A file that can't be read is set aside, not overwritten.
    static func load() -> GitIdentityConfig {
        guard FileManager.default.fileExists(atPath: file.path) else { return GitIdentityConfig() }
        if let data = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(GitIdentityConfig.self, from: data) { return c }
        try? FileManager.default.moveItem(at: file, to: root.appendingPathComponent("git-identities-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        return GitIdentityConfig()
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: Self.file, options: .atomic)
    }
}

/// One repository and who it commits as.
struct RepoCheck: Identifiable, Equatable {
    enum State: Equatable {
        case matches
        /// It's covered by an identity and would commit as someone else.
        case wrong
        /// No email is set, so Git makes one up from the Mac's name or refuses.
        case unset
        /// Nothing covers it, but it would commit differently from how you
        /// have committed there so far (the email).
        case unusual(String)
        case uncovered
        case ignored
    }

    enum Hook: Equatable {
        case none, installed
        /// It has its own hooks, which are left alone.
        case own
    }

    /// The main checkout; worktrees share its config and hooks.
    let path: String
    let email: String?
    let author: String?
    let identity: GitIdentity?
    let state: State
    var hook = Hook.none
    /// Files the secret check leaves alone there.
    var allowed: [String] = []

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    /// Changes when the problem does, so each is announced once.
    var alertKey: String { "\(path)|\(email ?? "")|\(identity?.email ?? "")" }
}

enum GitTool {
    /// /usr/bin/git without the developer tools is a stub that opens an
    /// installer, so this asks where they are and uses theirs directly
    /// (which also skips the stub's own start-up time).
    static let binary: String? = {
        for p in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        guard let r = try? shell("/usr/bin/xcode-select", ["-p"]), r.status == 0 else { return nil }
        let real = r.out.trimmingCharacters(in: .whitespacesAndNewlines) + "/usr/bin/git"
        return FileManager.default.isExecutableFile(atPath: real) ? real : nil
    }()

    static func run(_ path: String, _ args: [String]) -> ShellResult? {
        guard let binary else { return nil }
        return try? shell(binary, ["--no-pager", "-C", path] + args, env: ["GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"])
    }

    static func line(_ path: String, _ args: [String]) -> String? {
        guard let r = run(path, args), r.status == 0 else { return nil }
        let s = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

enum GitGuard {
    struct Report: Equatable {
        var repos: [RepoCheck] = []
        /// Folders macOS wouldn't let the app read.
        var blocked = 0
        var hooked: [String] = []
    }

    enum Found: Equatable { case repo(String), blocked, none }

    // MARK: Reading

    /// The main checkout of the repository `folder` is in.
    static func repo(at folder: String) -> Found {
        guard let r = GitTool.run(folder, ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir"]) else { return .none }
        guard r.status == 0 else { return r.err.contains("Operation not permitted") ? .blocked : .none }
        let lines = r.out.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.count == 2 else { return .none }
        // A submodule's folder is inside its parent's .git, not its own.
        return .repo(lines[1].hasSuffix("/.git") ? String(lines[1].dropLast(5)) : lines[0])
    }

    /// "Ann <ann@x.com> 1700000000 +0600" → ("Ann", "ann@x.com").
    static func parse(ident: String) -> (name: String, email: String)? {
        guard let open = ident.lastIndex(of: "<"), let close = ident[open...].firstIndex(of: ">") else { return nil }
        return (ident[..<open].trimmingCharacters(in: .whitespaces), String(ident[ident.index(after: open)..<close]))
    }

    /// Who a commit there would be by, as Git itself works it out (includes,
    /// author.email and all). Nil when Git would have to guess.
    static func author(in repo: String) -> (name: String, email: String)? {
        guard GitTool.line(repo, ["config", "--get-regexp", #"^(user|author)\.email$"#]) != nil else { return nil }
        return GitTool.line(repo, ["var", "GIT_AUTHOR_IDENT"]).flatMap(parse)
    }

    /// The email most of your recent commits there used, when it isn't
    /// `email`: at least three, and none with `email`. `mine` says which
    /// authors are you.
    static func usual(_ authors: [String], instead email: String, mine: Set<String>) -> String? {
        let me = authors.map { $0.lowercased() }.filter(mine.contains)
        guard !me.contains(email.lowercased()) else { return nil }
        let counts = Dictionary(me.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.filter { $0.value >= 3 }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Repositories in `folder`, a few levels down.
    static func repos(in folder: String, depth: Int = 3, limit: Int = 3000) -> [String] {
        let fm = FileManager.default
        let skip: Set<String> = ["node_modules", "Pods", "vendor", "build", "dist", "DerivedData", "Library"]
        var out: [String] = [], queue = [(folder, 0)], seen = 0
        while !queue.isEmpty, seen < limit {
            let (path, level) = queue.removeFirst()
            seen += 1
            if fm.fileExists(atPath: path + "/.git") { out.append(path) }
            guard level < depth else { continue }
            let children = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                                                        options: [.skipsHiddenFiles])) ?? []
            for c in children where !skip.contains(c.lastPathComponent) {
                let v = try? c.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
                if v?.isDirectory == true, v?.isSymbolicLink != true, v?.isPackage != true { queue.append((c.path, level + 1)) }
            }
        }
        return out
    }

    /// Checks every repository around `folders` and the identities' folders,
    /// and brings the hooks in line with the settings.
    static func scan(_ config: GitIdentityConfig, folders: [String]) -> Report {
        var report = Report()
        var roots: [String] = []
        var seen = Set<String>()
        for f in folders + config.hooked + config.identities.flatMap(\.folders).flatMap({ repos(in: $0) }) {
            guard seen.insert(f).inserted, FileManager.default.fileExists(atPath: f) else { continue }
            switch repo(at: f) {
            case .repo(let root): if !roots.contains(root) { roots.append(root) }
            case .blocked: report.blocked += 1
            case .none: break
            }
        }
        let authors = Dictionary(uniqueKeysWithValues: roots.map { ($0, author(in: $0)) })
        let mine = Set((config.identities.map(\.email) + authors.values.compactMap { $0?.email }).map { $0.lowercased() })
        for root in roots {
            var check = self.check(root, author: authors[root] ?? nil, config: config, mine: mine)
            let checked = check.state != .ignored
            check.hook = GitHook.sync(root, identity: config.stopCommits && checked ? check.identity : nil, secrets: config.stopSecrets && checked)
            if config.stopSecrets && checked { check.allowed = SecretGuard.allowed(in: root) }
            if check.hook == .installed { report.hooked.append(root) }
            report.repos.append(check)
        }
        report.repos.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return report
    }

    static func check(_ root: String, author: (name: String, email: String)?, config: GitIdentityConfig, mine: Set<String>) -> RepoCheck {
        let identity = config.identity(for: root)
        let state: RepoCheck.State
        if config.isIgnored(root) { state = .ignored }
        else if let identity { state = author.map { identity.matches($0.email) } == true ? .matches : .wrong }
        else if let author {
            let log = GitTool.line(root, ["log", "-n", "200", "--no-show-signature", "--format=%ae"]) ?? ""
            state = usual(log.split(whereSeparator: \.isNewline).map(String.init), instead: author.email, mine: mine).map { .unusual($0) } ?? .uncovered
        } else { state = .unset }
        return RepoCheck(path: root, email: author?.email, author: author?.name, identity: identity, state: state)
    }

    // MARK: Fixing

    /// Makes `repo` commit as `identity`, in that repository only.
    static func fix(_ repo: String, as identity: GitIdentity) throws {
        if let problem = identity.problem { throw AppError(problem) }
        for (key, value) in [("user.name", identity.name), ("user.email", identity.email)] {
            guard let r = GitTool.run(repo, ["config", "--local", key, value]) else { throw AppError("Git isn't installed.") }
            guard r.status == 0 else { throw AppError("Git couldn't change \((repo as NSString).lastPathComponent): \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))") }
        }
        // author.email, wherever it's set, beats user.email.
        guard let now = author(in: repo), identity.matches(now.email) else {
            throw AppError("\((repo as NSString).lastPathComponent) still commits with another email. Its Git config sets author.email, which comes before user.email.")
        }
    }
}

/// The pre-commit hook. It carries everything it needs, so it works with this
/// app closed, moved or deleted. When unsure it lets the commit through.
enum GitHook {
    /// Earlier versions wrote more after this, so it's matched as a prefix.
    static let marker = "# Added by Claude Profiles"

    static func script(_ identity: GitIdentity?, secrets: Bool) -> String {
        (["#!/bin/sh\n\(marker). Safe to delete.\nstatus=0"] + [identity.map(identityPart), secrets ? SecretGuard.hookPart : nil].compactMap { $0 } + ["exit $status\n"])
            .joined(separator: "\n\n")
    }

    private static func identityPart(_ identity: GitIdentity) -> String {
        func q(_ s: String) -> String { ClaudeCLI.quote(s) }
        let fix = "git config user.name \(q(identity.name)) && git config user.email \(q(identity.email))"
        return """
        want=\(q(identity.email))
        lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
        for who in AUTHOR COMMITTER; do
          ident=$(git var "GIT_${who}_IDENT" 2>/dev/null) || break
          email=${ident##*<}
          email=${email%%>*}
          if [ "$(lower "$email")" != "$(lower "$want")" ]; then
            {
              echo "Commit stopped by Claude Profiles: wrong Git identity."
              printf '  This project commits as  %s\\n' \(q("\(identity.label) <\(identity.email)>"))
              printf '  This commit would be by  %s\\n' "$email"
              printf 'To fix it:       %s\\n' \(q(fix))
              echo "If you meant it: git commit --no-verify"
            } >&2
            status=1
            break
          fi
        done
        """
    }

    /// Adds, updates or (with nothing to check) removes our hook. Never
    /// touches one it didn't write, nor a repository whose hooks live
    /// elsewhere (Husky and others).
    static func sync(_ repo: String, identity: GitIdentity?, secrets: Bool) -> RepoCheck.Hook {
        let fm = FileManager.default
        guard GitTool.line(repo, ["config", "core.hooksPath"]) == nil,
              let dir = GitTool.line(repo, ["rev-parse", "--path-format=absolute", "--git-path", "hooks"]),
              (try? fm.destinationOfSymbolicLink(atPath: dir)) == nil else { return .own }
        let file = dir + "/pre-commit"
        let exists = fm.fileExists(atPath: file) || (try? fm.destinationOfSymbolicLink(atPath: file)) != nil
        let current = try? String(contentsOfFile: file, encoding: .utf8)
        let ours = current?.hasPrefix("#!/bin/sh\n" + marker) == true
        if exists && !ours { return .own }
        guard identity != nil || secrets else {
            if ours { try? fm.removeItem(atPath: file) }
            return fm.fileExists(atPath: file) ? .installed : .none
        }
        let script = self.script(identity, secrets: secrets)
        if current == script, fm.isExecutableFile(atPath: file) { return .installed }
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try script.write(toFile: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
            return .installed
        } catch {
            return .none
        }
    }
}
