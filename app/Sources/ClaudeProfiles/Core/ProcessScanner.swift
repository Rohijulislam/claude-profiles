import Darwin
import Foundation

/// A running Claude Desktop main process (helpers and crashpad excluded).
struct ClaudeProcess: Equatable {
    let pid: pid_t
    /// The .app bundle the process runs from (original install or a clone).
    let bundlePath: String
    /// Value of --user-data-dir, or nil when launched without one.
    let userDataDir: String?
}

struct Stray: Equatable, Hashable {
    let slug: String
    let pid: pid_t
}

/// Which profile each running Claude belongs to.
struct RunningSnapshot: Equatable {
    var pids: [String: pid_t] = [:]   // Profile.id -> pid
    var bundles: [String: String] = [:]  // Profile.id -> bundle the process runs from
    /// Clone processes running WITHOUT their --user-data-dir. Claude's
    /// self-updater and a click on a stale Dock/Recents entry relaunch the
    /// clone bare, so it opens the default account under a profile's name.
    var strays: [Stray] = []
    /// Profiles running from the main Claude.app (opened with `open -n
    /// Claude.app --args --user-data-dir=…`). While one does, the Dock's and
    /// Spotlight's Claude bring that profile forward instead of Default.
    var inMainApp: Set<String> = []
}

enum ProcessScanner {
    /// All instances share one binary name and differ only in --user-data-dir,
    /// so ps (for argv) plus proc_pidpath (for the exact executable) is the
    /// reliable way to tell them apart.
    static func scan() -> [ClaudeProcess] {
        guard let r = try? shell("/bin/ps", ["-axww", "-o", "pid=,command="]) else { return [] }
        var found: [ClaudeProcess] = []
        for raw in r.out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.contains("/Contents/MacOS/Claude"),
                  let space = line.firstIndex(of: " "),
                  let pid = pid_t(line[..<space]),
                  let exe = executablePath(pid),
                  exe.hasSuffix(".app/Contents/MacOS/Claude") else { continue }
            let bundle = String(exe.dropLast("/Contents/MacOS/Claude".count))
            let command = String(line[line.index(after: space)...])
            found.append(ClaudeProcess(pid: pid, bundlePath: bundle, userDataDir: userDataDir(in: command)))
        }
        return found
    }

    static func snapshot(for profiles: [Profile]) -> RunningSnapshot {
        snapshot(of: scan(), for: profiles, mainApp: Paths.claudeApp?.path)
    }

    /// Which profile each process is, given the main Claude.app's path.
    static func snapshot(of processes: [ClaudeProcess], for profiles: [Profile], mainApp: String?) -> RunningSnapshot {
        var snap = RunningSnapshot()
        let byDir = Dictionary(profiles.map { (Paths.normalized($0.dataDir.path), $0) },
                               uniquingKeysWith: { a, _ in a })
        let knownSlugs = Set(profiles.map(\.slug))
        for proc in processes {
            if let dir = proc.userDataDir {
                if let p = byDir[Paths.normalized(dir)] {
                    snap.pids[p.id] = proc.pid
                    snap.bundles[p.id] = proc.bundlePath
                    if !p.isDefault, !Paths.isClone(proc.bundlePath),
                       let main = mainApp, Paths.normalized(main) == Paths.normalized(proc.bundlePath) {
                        snap.inMainApp.insert(p.id)
                    }
                }
            } else if Paths.isClone(proc.bundlePath) {
                let name = (proc.bundlePath as NSString).lastPathComponent
                let slug = String(name.dropFirst(Paths.dataPrefix.count).dropLast(".app".count))
                if knownSlugs.contains(slug) { snap.strays.append(Stray(slug: slug, pid: proc.pid)) }
            } else {
                snap.pids[Profile.defaultID] = proc.pid
                snap.bundles[Profile.defaultID] = proc.bundlePath
            }
        }
        return snap
    }

    /// The --user-data-dir value. ps joins argv with spaces, so the value runs
    /// to the next " --" flag or the end of the line (paths here contain spaces).
    static func userDataDir(in command: String) -> String? {
        guard let r = command.range(of: "--user-data-dir=") else { return nil }
        var rest = command[r.upperBound...]
        if let next = rest.range(of: " --") { rest = rest[..<next.lowerBound] }
        if let url = rest.range(of: " claude://") { rest = rest[..<url.lowerBound] }
        var value = String(rest).trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
        }
        return value.isEmpty ? nil : value
    }

    static func executablePath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0
    }
}
