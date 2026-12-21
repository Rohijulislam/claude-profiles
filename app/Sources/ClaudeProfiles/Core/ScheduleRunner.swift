import AppKit
import Foundation

/// The Claude Code command-line tool, run as a given profile's account.
enum ClaudeCLI {
    struct Auth: Equatable {
        let loggedIn: Bool
        let email: String?
        let organization: String?
    }

    /// The newest `claude`: Claude Desktop keeps its own copy in each
    /// profile's data folder (claude-code/<version>/…); after those, the usual
    /// install places.
    static func binary(_ profiles: [Profile] = ProfileService.loadProfiles()) -> URL? {
        let fm = FileManager.default
        if let custom = UserDefaults.standard.string(forKey: "claudeCLIPath"), fm.isExecutableFile(atPath: custom) {
            return URL(fileURLWithPath: custom)
        }
        var best: (version: [Int], url: URL)?
        let dirs = [Paths.defaultDataDir] + profiles.map(\.dataDir)
        for dir in Set(dirs) {
            let root = dir.appendingPathComponent("claude-code", isDirectory: true)
            guard let versions = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            for v in versions {
                let parts = v.split(separator: ".").compactMap { Int($0) }
                guard parts.count >= 2, let hashes = try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(v).path) else { continue }
                for h in hashes {
                    let exe = root.appendingPathComponent("\(v)/\(h)/claude.app/Contents/MacOS/claude")
                    guard fm.isExecutableFile(atPath: exe.path) else { continue }
                    if best == nil || parts.lexicographicallyPrecedes(best!.version) == false && parts != best!.version {
                        best = (parts, exe)
                    }
                }
            }
        }
        if let best { return best.url }
        let home = Paths.home.path
        for path in ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.local/bin/claude", "\(home)/.claude/local/claude"]
            where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// CLAUDE_CONFIG_DIR for a profile; the default install uses ~/.claude.
    static func configDir(_ p: Profile) -> String? { p.isDefault ? nil : Paths.configDir(p.slug).path }

    /// A clean environment: nothing inherited from a Claude session that
    /// happens to have started this app, plus the profile's config folder
    /// and your login shell's PATH (so git, node and friends are found).
    static func environment(_ p: Profile) -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { key, _ in
            !key.hasPrefix("CLAUDE") && !key.hasPrefix("ANTHROPIC") && key != "AI_AGENT" && !key.hasPrefix("__CF")
        }
        env["PATH"] = loginPath
        env["HOME"] = Paths.home.path
        if let dir = configDir(p) { env["CLAUDE_CONFIG_DIR"] = dir }
        return env
    }

    static let pathKey = "schedulePATH"
    static let fallbackPath = "/opt/homebrew/bin:/usr/local/bin:\(Paths.home.path)/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    static var loginPath: String {
        UserDefaults.standard.string(forKey: pathKey).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackPath
    }

    /// Reads PATH from your login shell once (the app itself starts with a
    /// bare one) and keeps it for runs.
    static func captureLoginPath() {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: shell)
        task.arguments = ["-lc", "printf '%s' \"$PATH\""]
        let out = Pipe()
        task.standardOutput = out
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return }
        let deadline = Date().addingTimeInterval(5)
        while task.isRunning && Date() < deadline { usleep(50_000) }
        if task.isRunning { task.terminate(); return }
        let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard path.contains("/usr/bin") else { return }
        UserDefaults.standard.set(path, forKey: pathKey)
    }

    /// Whether Claude Code is signed in for this profile (`claude auth status`).
    static func auth(_ p: Profile, binary: URL?) -> Auth? {
        guard let binary else { return nil }
        let task = Process()
        task.executableURL = binary
        task.arguments = ["auth", "status", "--json"]
        task.environment = environment(p)
        let out = Pipe()
        task.standardOutput = out
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return Auth(loggedIn: json["loggedIn"] as? Bool ?? false,
                    email: json["email"] as? String,
                    organization: json["orgName"] as? String)
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Opens Terminal running `script` (a .command file, so macOS hands it
    /// to Terminal).
    static func openInTerminal(_ name: String, _ script: String) throws {
        try FileManager.default.createDirectory(at: Paths.toolDir, withIntermediateDirectories: true)
        let url = Paths.toolDir.appendingPathComponent("\(name).command")
        try ("#!/bin/bash\n" + script + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        NSWorkspace.shared.open(url)
    }

    private static func exportLines(_ p: Profile) -> String {
        var lines = ["export PATH=\(quote(loginPath))"]
        lines.append("unset ANTHROPIC_BASE_URL ANTHROPIC_API_KEY CLAUDECODE")
        if let dir = configDir(p) { lines.append("export CLAUDE_CONFIG_DIR=\(quote(dir))") }
        return lines.joined(separator: "\n")
    }

    /// One-time sign-in so scheduled runs can use this account.
    static func signIn(_ p: Profile, email: String?) throws {
        guard let bin = binary() else { throw AppError("Claude Code isn't installed. Open Claude Desktop's Code tab once, or install Claude Code.") }
        var login = "\(quote(bin.path)) auth login --claudeai"
        if let email { login += " --email \(quote(email))" }
        try openInTerminal("sign-in-\(p.slug.isEmpty ? "default" : p.slug)", """
            \(exportLines(p))
            clear
            echo "Sign in to Claude Code for \(p.displayName)'s scheduled prompts."
            echo "Your browser opens claude.ai. Sign in as \(email ?? "this profile's account"), then approve."
            echo
            \(login)
            echo
            echo "Done. Close this window and go back to Claude Profiles."
            """)
    }

    /// Continues a run's conversation in Terminal, as its account, in its folder.
    static func resumeInTerminal(_ run: ScheduleRun, profile p: Profile) throws {
        guard let bin = binary(), let session = run.sessionID else { throw AppError("This run has no conversation to continue.") }
        try openInTerminal("resume-\(run.id)", """
            \(exportLines(p))
            cd \(quote(run.folder)) || exit 1
            exec \(quote(bin.path)) --resume \(quote(session))
            """)
    }

    /// Claude Desktop imports a Claude Code session from ~/.claude/projects;
    /// runs for other profiles live in their own config folder, so a copy
    /// goes there first.
    static func prepareForDesktop(_ run: ScheduleRun, profile p: Profile) {
        // A profile that keeps Claude Code separate reads the run's own folder already.
        guard p.claudeCode == .shared, let session = run.sessionID, let dir = configDir(p) else { return }
        let fm = FileManager.default
        let projects = URL(fileURLWithPath: dir).appendingPathComponent("projects")
        guard let folders = try? fm.contentsOfDirectory(atPath: projects.path) else { return }
        for folder in folders {
            let src = projects.appendingPathComponent("\(folder)/\(session).jsonl")
            guard fm.fileExists(atPath: src.path) else { continue }
            let destDir = Paths.home.appendingPathComponent(".claude/projects/\(folder)", isDirectory: true)
            try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            let dest = destDir.appendingPathComponent("\(session).jsonl")
            try? fm.removeItem(at: dest)
            try? fm.copyItem(at: src, to: dest)
            return
        }
    }
}

/// Runs scheduled prompts.
enum ScheduleRunner {
    static let finishedNote = Notification.Name("local.claude-profiles.scheduleRun")

    /// Starts every run that's due, each as its own process, and returns.
    static func runDue(now: Date = Date()) {
        for (task, fire) in Schedules.due(Schedules.load(), runs: Schedules.runs(), now: now) {
            spawn(task.id, fire: fire)
        }
    }

    /// `ClaudeProfiles schedule run <id> [--fire <epoch>]`, detached, so a run
    /// outlives whoever started it.
    static func spawn(_ taskID: String, fire: Date?) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Paths.executable)
        task.arguments = ["schedule", "run", taskID] + (fire.map { ["--fire", "\(Int($0.timeIntervalSince1970))"] } ?? [])
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
    }

    /// Runs one task to the end (the `schedule run` process). A scheduled
    /// fire runs only if this process wins its claim.
    @discardableResult
    static func run(_ taskID: String, fire: Date?, now: Date = Date()) -> ScheduleRun? {
        var tasks = Schedules.load()
        guard let i = tasks.firstIndex(where: { $0.id == taskID }) else { return nil }
        let task = tasks[i]
        let manual = fire == nil
        let id = manual ? "\(taskID)-now-\(Int(now.timeIntervalSince1970))" : Schedules.runID(taskID, fire!)
        var run = ScheduleRun(id: id, taskID: taskID, fireAt: fire ?? now, manual: manual, started: now,
                              prompt: task.prompt, folder: task.folder, profileID: task.profileID)
        guard Schedules.claim(run) else { return nil }
        // A one-time schedule is spent once it starts.
        if task.schedule.isOnce && !manual {
            tasks[i].enabled = false
            try? Schedules.save(tasks)
            try? ScheduleAgent.sync(tasks)
        }
        defer {
            Schedules.save(run)
            DistributedNotificationCenter.default().postNotificationName(finishedNote, object: run.id, userInfo: nil,
                                                                          deliverImmediately: true)
        }
        let profiles = ProfileService.loadProfiles()
        guard let profile = profiles.first(where: { $0.id == task.profileID }) else {
            return finish(&run, .failed, error: "Its profile no longer exists.")
        }
        guard FileManager.default.fileExists(atPath: task.folder) else {
            return finish(&run, .failed, error: "The folder \(task.folder) isn't there.")
        }
        guard let bin = ClaudeCLI.binary(profiles) else {
            return finish(&run, .failed, error: "Claude Code isn't installed. Open Claude Desktop's Code tab once, or install Claude Code.")
        }

        let process = Process()
        process.executableURL = bin
        process.currentDirectoryURL = URL(fileURLWithPath: task.folder)
        process.environment = ClaudeCLI.environment(profile)
        process.arguments = arguments(task)
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        FileManager.default.createFile(atPath: run.logURL.path, contents: nil)
        let log = try? FileHandle(forWritingTo: run.logURL)
        do {
            try process.run()
        } catch {
            return finish(&run, .failed, error: "Couldn't start Claude Code: \(error.localizedDescription)")
        }
        run.pid = process.processIdentifier
        Schedules.save(run)

        // Stop runs that outlive their limit.
        let limit = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(task.maxMinutes * 60), execute: limit)

        var parser = StreamParser()
        var stderrText = Data()
        let errReader = DispatchQueue(label: "schedule.stderr")
        errReader.async {
            let data = err.fileHandleForReading.readDataToEndOfFile()
            stderrText = data
            log?.write(data)
        }
        let reader = out.fileHandleForReading
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            log?.write(chunk)
            let sessionBefore = parser.sessionID
            parser.feed(chunk)
            if parser.sessionID != sessionBefore {
                run.sessionID = parser.sessionID
                Schedules.save(run)
            }
        }
        process.waitUntilExit()
        limit.cancel()
        errReader.sync {}
        try? log?.close()

        run.sessionID = parser.sessionID ?? run.sessionID
        run.turns = parser.turns
        run.durationMs = parser.durationMs
        run.result = parser.result ?? parser.lastText
        if let stopped = Schedules.runs().first(where: { $0.id == run.id }), stopped.status == .stopped {
            return finish(&run, .stopped, error: stopped.error)
        }
        if process.terminationReason == .uncaughtSignal {
            return finish(&run, .failed, error: "Stopped after \(task.maxMinutes) minutes, its time limit.")
        }
        if parser.isError || process.terminationStatus != 0 {
            let why = parser.isError ? (parser.result ?? parser.errorSubtype) : nil
            let tail = String(data: stderrText, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return finish(&run, .failed, error: Self.explain(why ?? tail?.split(separator: "\n").last.map(String.init)
                                                                   ?? "Claude Code exited with code \(process.terminationStatus)."))
        }
        return finish(&run, .succeeded, error: nil)
    }

    private static func finish(_ run: inout ScheduleRun, _ status: ScheduleRun.Status, error: String?) -> ScheduleRun {
        run.status = status
        run.error = error
        run.finished = Date()
        run.pid = nil
        return run
    }

    /// Plain words for the errors people actually hit.
    static func explain(_ message: String) -> String {
        let m = message.lowercased()
        if m.contains("login") || m.contains("log in") || m.contains("not logged") || m.contains("invalid api key") || m.contains("authenticat") {
            return "Claude Code isn't signed in for this profile. Use Set Up in Schedules, then run it again."
        }
        if m.contains("usage limit") || m.contains("rate limit") { return "This account hit its usage limit. " + message }
        return message
    }

    static func arguments(_ task: ScheduledPrompt) -> [String] {
        // A prompt that starts with "-" would read as an option.
        let prompt = task.prompt.hasPrefix("-") ? " " + task.prompt : task.prompt
        var args = ["-p", prompt, "--output-format", "stream-json", "--verbose",
                    "--permission-mode", task.permission.mode, "-n", "⏰ " + task.name]
        if let model = task.model, !model.isEmpty { args += ["--model", model] }
        return args
    }

    /// Stops a run in progress.
    static func stop(_ run: ScheduleRun) {
        var r = run
        r.status = .stopped
        r.error = "Stopped by you."
        Schedules.save(r)
        if let pid = run.pid { kill(pid, SIGTERM) }
    }

    /// Reads Claude Code's stream-json output as it arrives.
    struct StreamParser {
        private var buffer = Data()
        private(set) var sessionID: String?
        private(set) var result: String?
        private(set) var lastText: String?
        private(set) var turns: Int?
        private(set) var durationMs: Int?
        private(set) var isError = false
        private(set) var errorSubtype: String?

        mutating func feed(_ data: Data) {
            buffer.append(data)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                handle(Data(line))
            }
        }

        private mutating func handle(_ line: Data) {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            if let s = obj["session_id"] as? String, !s.isEmpty { sessionID = s }
            switch obj["type"] as? String {
            case "assistant":
                let content = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                    .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { lastText = text }
            case "result":
                result = (obj["result"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                turns = obj["num_turns"] as? Int
                durationMs = obj["duration_ms"] as? Int
                isError = obj["is_error"] as? Bool ?? false
                let subtype = obj["subtype"] as? String
                if subtype != nil && subtype != "success" { isError = true; errorSubtype = subtype }
            default:
                break
            }
        }
    }
}

/// The launchd agent that wakes the scheduler at each schedule's minute.
enum ScheduleAgent {
    static let label = "local.claude-profiles.schedules"
    static var plistURL: URL { Paths.home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }

    /// Rewrites and reloads the agent for the enabled schedules; removes it
    /// when there are none.
    static func sync(_ tasks: [ScheduledPrompt]) throws {
        guard Paths.isRunningFromBundle else { return }
        let intervals = tasks.filter(\.enabled).flatMap(\.schedule.launchdIntervals)
        var unique: [[String: Int]] = []
        for i in intervals where !unique.contains(i) { unique.append(i) }
        if unique.isEmpty {
            launchctl(["bootout", "gui/\(getuid())/\(label)"])
            try? FileManager.default.removeItem(at: plistURL)
            return
        }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [Paths.executable, "schedule", "run-due"],
            "StartCalendarInterval": unique,
            "AbandonProcessGroup": true,
            "EnvironmentVariables": ["PATH": ClaudeCLI.loginPath],
            "StandardOutPath": Paths.toolDir.appendingPathComponent("schedules-agent.log").path,
            "StandardErrorPath": Paths.toolDir.appendingPathComponent("schedules-agent.log").path,
            "ProcessType": "Interactive",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        if (try? Data(contentsOf: plistURL)) == data && isLoaded { return }
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: plistURL, options: .atomic)
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        let status = launchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
        if status != 0 { throw AppError("macOS didn't accept the schedule (launchctl \(status)).") }
    }

    static var isLoaded: Bool { launchctl(["print", "gui/\(getuid())/\(label)"]) == 0 }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = args
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return -1 }
        task.waitUntilExit()
        return task.terminationStatus
    }
}
