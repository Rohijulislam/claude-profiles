import AppKit
import Foundation

/// Command-line mode: the app's own binary doubles as the CLI.
///
///   "/Applications/Claude Profiles.app/Contents/MacOS/ClaudeProfiles" list
///
/// Spotlight launchers call `launch <slug>` through here.
enum CLI {
    static let commands: Set<String> = [
        "list", "ls", "launch", "open", "add", "adopt", "remove", "rm", "types", "colors", "storage", "activity", "limits", "agents", "schedule", "identity", "secrets",
        "login-item", "help", "--help", "-h", "version", "--version",
    ]

    static func run(_ args: [String]) -> Int32 {
        var rest = args
        let cmd = rest.removeFirst()
        do {
            switch cmd {
            case "list", "ls": list()
            case "launch": try launch(rest)
            case "open": try open(rest)
            case "add": try add(rest)
            case "adopt": try adopt(rest)
            case "remove", "rm": try remove(rest)
            case "types": types()
            case "storage": storage()
            case "activity": activity(rest)
            case "limits": limits(rest)
            case "agents": agents()
            case "schedule": try schedule(rest)
            case "identity": try identity(rest)
            case "secrets": try secrets(rest)
            case "colors": print(ProfileColor.palette.map(\.rawValue).joined(separator: " ") + "  (or #RRGGBB)")
            case "login-item": try loginItem(rest)
            case "version", "--version": print(version)
            default: help()
            }
            return 0
        } catch {
            fputs("\(name): \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static var name: String { "claude-profiles" }

    private static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
    }

    private static func pad(_ s: String, _ n: Int) -> String {
        s.count >= n ? s + " " : s.padding(toLength: n, withPad: " ", startingAt: 0)
    }

    private static func list() {
        let profiles = ProfileService.loadProfiles()
        let types = TypeStore.all()
        let snap = ProcessScanner.snapshot(for: profiles)
        let width = max(12, profiles.map { $0.displayName.count }.max() ?? 0) + 2
        print(pad("NAME", width) + pad("ID", width) + pad("TYPE", 12) + pad("COLOR", 9) + pad("ACCOUNT", 28) + "STATE")
        for p in profiles {
            let state = snap.pids[p.id].map { "running (pid \($0))" } ?? "stopped"
            let type = TypeStore.find(p.typeID, in: types)?.name ?? "—"
            let account: String
            switch SignIn.state(of: p.dataDir) {
            case .signedIn: account = Account.info(for: p)?.email ?? "signed in"
            case .signedOut: account = "not signed in"
            case .unknown: account = "—"
            }
            print(pad(p.displayName, width) + pad(p.isDefault ? "default" : p.slug, width)
                  + pad(type, 12) + pad(p.color.rawValue, 9) + pad(account, 28) + state)
        }
        let unmanaged = ProfileService.unmanagedFolders()
        if !unmanaged.isEmpty {
            print("\nNot managed yet: " + unmanaged.joined(separator: ", ") + "   (\(name) adopt <name>)")
        }
    }

    /// Disk use per profile, and how much sharing Claude's VM would free.
    private static func storage() {
        let profiles = ProfileService.loadProfiles()
        let width = max(12, profiles.map { $0.displayName.count }.max() ?? 0) + 2
        print(pad("NAME", width) + pad("TOTAL", 11) + pad("CLAUDE VM", 11) + pad("CODE", 11) + pad("CACHES", 11) + "OTHER")
        for p in profiles {
            let r = Storage.report(for: p.dataDir)
            print(pad(p.displayName, width) + pad(r.total.byteString, 11) + pad(r.vm.byteString, 11)
                  + pad(r.code.byteString, 11) + pad(r.caches.byteString, 11) + r.other.byteString)
        }
        let e = VMSharing.estimate(ProfileStore.sharingOrder(profiles).map(\.dataDir))
        print("\nClaude VM: \(e.shared.byteString) already shared, up to \(e.reclaimable.byteString) more can be freed"
              + (e.reclaimable > 0 ? " (Profiles › Free Up Disk Space… in the app)." : "."))
    }

    /// Active time, prompts, tokens and sessions per profile, from Claude Code
    /// Scheduled prompts. launchd runs `schedule run-due` at each schedule's
    /// minute; `schedule run` is one run, started detached by run-due or the app.
    private static func schedule(_ args: [String]) throws {
        var rest = args
        let sub = rest.isEmpty ? "list" : rest.removeFirst()
        switch sub {
        case "run-due":
            ScheduleRunner.runDue()
        case "run":
            guard let id = rest.first else { throw AppError("Usage: \(name) schedule run <id> [--fire <epoch>]") }
            let fire = rest.firstIndex(of: "--fire").flatMap { i in rest.indices.contains(i + 1) ? Double(rest[i + 1]) : nil }
                .map { Date(timeIntervalSince1970: $0) }
            guard let run = ScheduleRunner.run(id, fire: fire) else {
                print("Not run: unknown schedule, or that time already ran.")
                return
            }
            print("\(run.status.rawValue)\(run.error.map { ": " + $0 } ?? "")")
            if let r = run.result { print(r) }
        case "list":
            let tasks = Schedules.load()
            if tasks.isEmpty { print("No scheduled prompts."); return }
            let names = Dictionary(ProfileService.loadProfiles().map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
            for t in tasks {
                let next = t.enabled ? t.schedule.next(after: Date()).map { "next " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "no next run" : "paused"
                print("\(t.id)  \(t.name) · \(names[t.profileID] ?? t.profileID) · \((t.folder as NSString).lastPathComponent) · \(t.schedule.summary) · \(next)")
            }
        default:
            throw AppError("Unknown: schedule \(sub). Try list, run-due or run <id>.")
        }
    }

    /// Who the project in a folder (default: this one) commits as, and
    /// whether that's right. Fails when it isn't, so scripts can use it.
    private static func identity(_ args: [String]) throws {
        let fixing = args.first == "fix"
        let given = args.first == "fix" || args.first == "check" ? args.dropFirst().first : args.first
        let folder = given.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).path } ?? FileManager.default.currentDirectoryPath
        guard case .repo(let root) = GitGuard.repo(at: folder) else { throw AppError("\(folder) isn't in a Git repository.") }
        let config = GitIdentityConfig.load()
        let expected = config.isIgnored(root) ? nil : config.identity(for: root)
        if fixing {
            guard let expected else { throw AppError("No identity covers this project. Add one in the app, under Git Identity.") }
            try GitGuard.fix(root, as: expected)
        }
        let author = GitGuard.author(in: root)
        print("\(root)\n  commits as   \(author.map { "\($0.name) <\($0.email)>" } ?? "no email set")")
        print("  should be    \(expected.map { "\($0.label) <\($0.email)>" } ?? "no identity covers it")")
        if let expected, author.map({ expected.matches($0.email) }) != true {
            throw AppError("Wrong Git identity. Run \(name) identity fix to change this project.")
        }
    }

    /// Secrets in what's staged, or with --all in every file Git has. Fails
    /// when it finds any, so a project's own pre-commit hook can use it.
    private static func secrets(_ args: [String]) throws {
        let all = args.contains("--all")
        let folder = args.first { $0 != "--all" }.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).path } ?? FileManager.default.currentDirectoryPath
        guard let root = GitTool.line(folder, ["rev-parse", "--show-toplevel"]) else { throw AppError("\(folder) isn't in a Git repository.") }
        guard let found = try SecretGuard.check(root, all ? .everything : .staged) else {
            print(all ? "No secrets found." : "No secrets found in what's staged.")
            return
        }
        print(found)
        throw AppError("Secrets found.")
    }

    /// The Agent Inbox in text: every recent Claude Code session by state.
    private static func agents() {
        let profiles = ProfileService.loadProfiles()
        let names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let today = Calendar.current.startOfDay(for: Date())
        let sessions = AgentInbox.Scanner().scan(profiles).filter { $0.state != .done || $0.lastActivity >= today }
        if sessions.isEmpty { print("No Claude Code sessions today."); return }
        for state in AgentSession.State.allCases {
            let group = sessions.filter { $0.state == state }
            guard !group.isEmpty else { continue }
            print("\(state.title.uppercased()) (\(group.count))")
            for s in group {
                let when = s.state == .working
                    ? "for " + Date().timeIntervalSince(s.turnStarted ?? s.lastActivity).durationString
                    : RelativeTime.short(s.lastActivity)
                print("  \(names[s.profileID] ?? s.profileID) · \(s.title) · \(s.folderName ?? "—") · \(when)")
                if let d = s.detail { print("      \(d.prefix(140))") }
            }
        }
    }

    /// Each profile's plan limits, asked of claude.ai (macOS may ask for
    /// keychain access first), or the app's last saved copy with --saved.
    private static func limits(_ args: [String]) {
        let profiles = ProfileService.loadProfiles()
        var rows: [(Profile, Result<PlanLimits, LimitsProblem>)] = []
        if args.contains("--saved") {
            let saved = LimitsFile.load()
            rows = profiles.map { p in (p, saved[p.id].map { .success($0) } ?? .failure(.failed("nothing saved"))) }
        } else {
            let done = DispatchSemaphore(value: 0)
            Task {
                for p in profiles {
                    do { rows.append((p, .success(try await PlanLimitsClient.fetch(p)))) }
                    catch let e as LimitsProblem { rows.append((p, .failure(e))) }
                    catch { rows.append((p, .failure(.failed(error.localizedDescription)))) }
                }
                done.signal()
            }
            done.wait()
        }
        let width = max(10, profiles.map { $0.displayName.count }.max() ?? 0) + 2
        let now = Date()
        print(pad("NAME", width) + pad("5-HOUR", 8) + pad("RESETS", 26) + pad("WEEKLY", 8) + pad("RESETS", 26) + "OTHER")
        for (p, result) in rows {
            switch result {
            case .success(let raw):
                let l = raw.current(at: now)
                func cell(_ w: LimitWindow?) -> String {
                    guard let w else { return pad("—", 8) + pad("", 26) }
                    let reset = w.resetsAt.map { r in
                        let when = Calendar.current.isDate(r, inSameDayAs: now)
                            ? r.formatted(date: .omitted, time: .shortened)
                            : r.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                        return "in " + ResetTime.short(r, now: now) + " (" + when + ")"
                    } ?? "—"
                    return pad(LimitStyle.percent(w), 8) + pad(reset, 26)
                }
                let other = l.others.map { "\($0.shortTitle) \(LimitStyle.percent($0))" }.joined(separator: ", ")
                print(pad(p.displayName, width) + cell(l.session) + cell(l.weekly) + (other.isEmpty ? "—" : other))
            case .failure(let problem):
                print(pad(p.displayName, width) + problem.message)
            }
        }
    }

    /// history and window time. `activity [days]`, default 7.
    private static func activity(_ args: [String]) {
        let days = args.first.flatMap(Int.init) ?? 7
        let profiles = ProfileService.loadProfiles()
        let started = Date()
        let transcripts = CodeHistory.refresh(profiles)
        let sessions = profiles.flatMap(CodeHistory.sessions(for:))
        let insights = InsightsBuilder.build(profiles: profiles, sessions: sessions,
                                             transcripts: transcripts, window: ActivityFile.load())
        let keys = ActivityLog.dayKeys(count: days, ending: Date())
        let stats = insights.stats(keys)
        let width = max(12, profiles.map { $0.displayName.count }.max() ?? 0) + 2
        print("Last \(days) day\(days == 1 ? "" : "s") (\(transcripts.count) transcripts read in \(String(format: "%.1f", Date().timeIntervalSince(started)))s)\n")
        print(pad("PROFILE", width) + pad("ACTIVE", 10) + pad("PROMPTS", 9) + pad("TOKENS", 9) + "SESSIONS")
        for p in profiles {
            let d = stats[p.id] ?? DayStats()
            print(pad(p.displayName, width) + pad(d.active.durationString, 10) + pad("\(d.prompts)", 9)
                  + pad(d.tokens.compactString, 9) + "\(d.sessions)")
        }
        let top = insights.projects(in: keys).prefix(5)
        if !top.isEmpty {
            print("\nTop projects")
            for p in top { print("  " + pad(p.name, 28) + pad(p.seconds.durationString, 10) + "\(p.prompts) prompts") }
        }
    }

    private static func types() {
        for t in TypeStore.all() {
            print(pad(t.name, 16) + pad(t.color, 9) + pad(t.symbol, 28) + t.note)
        }
    }

    private static func profile(_ args: [String], usage: String) throws -> Profile {
        guard let q = args.first else { throw AppError("usage: \(name) \(usage)") }
        guard let p = ProfileService.find(q) else { throw AppError("no profile named “\(q)”. Run: \(name) list") }
        return p
    }

    private static func launch(_ args: [String]) throws {
        let p = try profile(args, usage: "launch <name>")
        switch try ProfileService.launch(p) {
        case .launched: print("Launched \(p.displayName).")
        case .focused: print("\(p.displayName) is already running; brought it forward.")
        }
    }

    private static func open(_ args: [String]) throws {
        let p = try profile(args, usage: "open <name> <claude://…>")
        guard args.count > 1, let url = URL(string: args[1]), url.scheme == "claude" else {
            throw AppError("usage: \(name) open <name> <claude://…>")
        }
        try ProfileService.open(url, in: p)
        print("Sent the link to \(p.displayName).")
    }

    /// Parses `--color`, `--note`, `--type`; the remaining words are the name.
    private static func options(_ args: [String]) throws -> (name: String?, color: ProfileColor?, note: String?, type: ProfileType?) {
        var name: String?
        var color: ProfileColor?
        var note: String?
        var type: ProfileType?
        var i = 0
        func value() throws -> String {
            i += 1
            guard i < args.count else { throw AppError("\(args[i - 1]) needs a value") }
            return args[i]
        }
        while i < args.count {
            switch args[i] {
            case "--color":
                let v = try value()
                guard let c = ProfileColor(rawValue: v) else {
                    throw AppError("colors: " + ProfileColor.palette.map(\.rawValue).joined(separator: ", ") + ", or #RRGGBB")
                }
                color = c
            case "--note": note = try value()
            case "--type":
                let v = try value()
                guard let t = TypeStore.find(v) else { throw AppError("no type named “\(v)”. Run: \(self.name) types") }
                type = t
            default:
                name = name.map { $0 + " " + args[i] } ?? args[i]
            }
            i += 1
        }
        return (name, color, note, type)
    }

    private static func add(_ args: [String]) throws {
        let o = try options(args)
        guard let pname = o.name else {
            throw AppError("usage: \(name) add <name> [--type Work] [--color blue|#RRGGBB] [--note text]")
        }
        let color = o.color ?? o.type?.profileColor ?? .orange
        let p = try ProfileService.create(name: pname, color: color, note: o.note ?? o.type?.note ?? "", typeID: o.type?.id)
        Launchers.sync(ProfileService.loadProfiles())
        print("Created \(p.displayName) (\(Paths.dataDir(p.slug).path)). Launch it with: \(name) launch \(p.slug)")
    }

    private static func adopt(_ args: [String]) throws {
        let o = try options(args)
        guard let folder = o.name else { throw AppError("usage: \(name) adopt <name> [--type Work] [--color blue]") }
        let slug = folder.hasPrefix(Paths.dataPrefix) ? String(folder.dropFirst(Paths.dataPrefix.count)) : folder
        try ProfileService.adopt(slug: slug, color: o.color ?? o.type?.profileColor, typeID: o.type?.id)
        if let note = o.note ?? o.type?.note, !note.isEmpty {
            var meta = ProfileService.readMeta(slug)
            meta.note = meta.note ?? note
            try ProfileService.writeMeta(slug, meta)
        }
        Launchers.sync(ProfileService.loadProfiles())
        print("Adopted \(Paths.dataPrefix)\(slug). Its login and chats are kept. Launch it with: \(name) launch \(slug)")
    }

    private static func remove(_ args: [String]) throws {
        let p = try profile(args, usage: "remove <name> [--delete-data]")
        guard !p.isDefault else { throw AppError("the default install can't be removed") }
        let wipe = args.contains("--delete-data")
        try ProfileService.remove(p, deleteData: wipe)
        print(wipe ? "Removed \(p.displayName); its data folder is in the Trash."
                   : "Removed \(p.displayName). Data kept at \(p.dataDir.path).")
    }

    private static func loginItem(_ args: [String]) throws {
        switch args.first ?? "status" {
        case "on": try LoginItem.set(true)
        case "off": try LoginItem.set(false)
        case "status": break
        default: throw AppError("usage: \(name) login-item on|off|status")
        }
        print("Open at login: \(LoginItem.isEnabled ? "on" : "off")")
    }

    private static func help() {
        print("""
        \(AppInfo.productName) \(version): isolated Claude Desktop profiles

          \(name) list                              profiles and whether they run
          \(name) launch <name>                     launch a profile, or focus it
          \(name) open <name> <claude://…>          send a claude:// link to one profile
          \(name) add <name> [--type T] [--color C] [--note text]
          \(name) adopt <folder> [--type T] [--color C]   make an existing Claude-<name> folder a profile
          \(name) remove <name> [--delete-data]     (--delete-data moves data to the Trash)
          \(name) types                             profile types (edit them in the app)
          \(name) colors                            palette names (or use #RRGGBB)
          \(name) storage                           disk use per profile and VM space to free
          \(name) activity [days]                   time, prompts, tokens and projects (default 7 days)
          \(name) limits [--saved]                  5-hour and weekly limits and reset times
          \(name) agents                            Claude Code sessions: working, needing you, done
          \(name) schedule list                     scheduled prompts and their next run
          \(name) schedule run-due                  start every scheduled prompt that's due (launchd calls this)
          \(name) schedule run <id> [--fire <t>]    run one now and wait for it
          \(name) identity [check|fix] [folder]     which Git email a project commits with, and set it right
          \(name) secrets [--all] [folder]          look for keys and passwords in what's staged, or in every file
          \(name) login-item on|off|status          open the app at login

        Shared with the cdp script: same folders, same profiles.
        """)
    }
}
