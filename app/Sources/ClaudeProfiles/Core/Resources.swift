import Foundation

/// Memory and CPU of a running profile: its main process plus everything it
/// started (renderers, GPU, helpers, Claude Code sessions).
struct ResourceUsage: Equatable {
    var memory: Int64 = 0
    var cpu: Double = 0
    var processes = 0
}

enum Resources {
    struct Row { let pid: pid_t; let ppid: pid_t; let rssKB: Int64; let cpu: Double }

    static func sample(_ roots: [String: pid_t]) -> [String: ResourceUsage] {
        guard !roots.isEmpty,
              let r = try? shell("/bin/ps", ["-axo", "pid=,ppid=,rss=,%cpu="]) else { return [:] }
        return aggregate(parse(r.out), roots: roots)
    }

    static func parse(_ text: String) -> [Row] {
        text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 4, let pid = pid_t(f[0]), let ppid = pid_t(f[1]),
                  let rss = Int64(f[2]), let cpu = Double(f[3].replacingOccurrences(of: ",", with: "."))
            else { return nil }
            return Row(pid: pid, ppid: ppid, rssKB: rss, cpu: cpu)
        }
    }

    /// Sums each root's whole process tree.
    static func aggregate(_ rows: [Row], roots: [String: pid_t]) -> [String: ResourceUsage] {
        var children: [pid_t: [Row]] = [:]
        var byPid: [pid_t: Row] = [:]
        for r in rows { children[r.ppid, default: []].append(r); byPid[r.pid] = r }
        var out: [String: ResourceUsage] = [:]
        for (id, root) in roots {
            guard let top = byPid[root] else { continue }
            var usage = ResourceUsage()
            var queue = [top]
            var seen: Set<pid_t> = []
            while let r = queue.popLast() {
                guard seen.insert(r.pid).inserted else { continue }
                usage.memory += r.rssKB * 1024
                usage.cpu += r.cpu
                usage.processes += 1
                queue.append(contentsOf: children[r.pid] ?? [])
            }
            out[id] = usage
        }
        return out
    }
}
