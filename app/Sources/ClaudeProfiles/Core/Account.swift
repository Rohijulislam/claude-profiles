import Foundation

/// Which Claude account a profile is signed in as, read from its Claude Code
/// sign-in (`oauthAccount` in .claude.json). Claude Desktop keeps no plain
/// record of the account, and the Code tab signs in with the same one.
struct AccountInfo: Equatable {
    let email: String
    let organization: String?
    let name: String?

    /// "you@company.com · Company" for one-line display.
    var summary: String {
        [email, organization].compactMap { $0 }.joined(separator: " · ")
    }
}

enum Account {
    /// The profile's Claude Code config file.
    static func file(for profile: Profile) -> URL {
        profile.isDefault
            ? Paths.home.appendingPathComponent(".claude.json")
            : Paths.configDir(profile.slug).appendingPathComponent(".claude.json")
    }

    private static let lock = NSLock()
    private static var cache: [String: (modified: Date, info: AccountInfo?, id: String?)] = [:]
    private static let knownKey = "knownAccounts"

    /// The account a profile is signed in as. Claude Desktop files each
    /// profile's Code sessions under its account ID
    /// (claude-code-sessions/<account>/<org>/), so that ID is the reliable
    /// answer even when profiles share ~/.claude, whose .claude.json follows
    /// whichever account wrote last. The email for an ID comes from any
    /// .claude.json that has named it (backups included), remembered here.
    static func info(for profile: Profile, directory: [String: AccountInfo]? = nil) -> AccountInfo? {
        let known = directory ?? accounts()
        if let id = accountID(of: profile.dataDir), let hit = known[id] { return hit }
        // No Code sessions yet: the profile's own .claude.json, if it has one.
        return read(file(for: profile)).info
    }

    /// The account whose session record changed most recently: the one the
    /// profile is signed in as now (older accounts' folders stay behind).
    static func accountID(of dataDir: URL) -> String? {
        let root = dataDir.appendingPathComponent("claude-code-sessions", isDirectory: true)
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                                         options: [.skipsHiddenFiles]) else { return nil }
        // Depth-first: a top-level entry is an account folder, and everything
        // after it until the next one is inside it. (Counting path components
        // would break on /var vs /private/var.)
        var best: (date: Date, id: String)?
        var account: String?
        for case let url as URL in files {
            if files.level == 1 {
                account = UUID(uuidString: url.lastPathComponent) != nil ? url.lastPathComponent : nil
                continue
            }
            guard let account, url.pathExtension == "json",
                  let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { continue }
            if best == nil || date > best!.date { best = (date, account) }
        }
        return best?.id
    }

    /// Every account any .claude.json on this Mac has named, by account ID.
    static func accounts() -> [String: AccountInfo] {
        var known = remembered()
        var changed = false
        for url in sources() {
            let r = read(url)
            guard let id = r.id, let info = r.info, known[id] != info else { continue }
            known[id] = info
            changed = true
        }
        if changed { remember(known) }
        return known
    }

    private static func sources() -> [URL] {
        let fm = FileManager.default
        var out = [Paths.home.appendingPathComponent(".claude.json")]
        // Claude Code's own copies: ~/.claude.json.backup and ~/.claude/backups/.
        out += ((try? fm.contentsOfDirectory(at: Paths.home, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(".claude.json.") }
        let backups = Paths.home.appendingPathComponent(".claude/backups")
        out += ((try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(".claude.json") }
        out += ((try? fm.contentsOfDirectory(atPath: Paths.appSupport.path)) ?? [])
            .filter { $0.hasPrefix(Paths.dataPrefix) }
            .map { Paths.appSupport.appendingPathComponent("\($0)/claude-config/.claude.json") }
        return out.filter { fm.fileExists(atPath: $0.path) }
    }

    private struct Stored: Codable { let email: String; let organization: String?; let name: String? }

    private static func remembered() -> [String: AccountInfo] {
        guard let data = UserDefaults.standard.data(forKey: knownKey),
              let stored = try? JSONDecoder().decode([String: Stored].self, from: data) else { return [:] }
        return stored.mapValues { AccountInfo(email: $0.email, organization: $0.organization, name: $0.name) }
    }

    private static func remember(_ known: [String: AccountInfo]) {
        let stored = known.mapValues { Stored(email: $0.email, organization: $0.organization, name: $0.name) }
        if let data = try? JSONEncoder().encode(stored) { UserDefaults.standard.set(data, forKey: knownKey) }
    }

    /// Parsed again only when the file changes: it can grow to megabytes.
    private static func read(_ url: URL) -> (info: AccountInfo?, id: String?) {
        guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        else { return (nil, nil) }
        lock.lock()
        if let hit = cache[url.path], hit.modified == modified { lock.unlock(); return (hit.info, hit.id) }
        lock.unlock()
        let parsed = parseWithID(url)
        lock.lock()
        cache[url.path] = (modified, parsed.info, parsed.id)
        lock.unlock()
        return parsed
    }

    static func parse(_ url: URL) -> AccountInfo? { parseWithID(url).info }

    static func parseWithID(_ url: URL) -> (info: AccountInfo?, id: String?) {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = json["oauthAccount"] as? [String: Any],
              let email = account["emailAddress"] as? String, !email.isEmpty
        else { return (nil, nil) }
        func text(_ key: String) -> String? {
            (account[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        return (AccountInfo(email: email, organization: text("organizationName"), name: text("displayName")),
                text("accountUuid"))
    }

    static func all(_ profiles: [Profile]) -> [String: AccountInfo] {
        let known = accounts()
        var out: [String: AccountInfo] = [:]
        for p in profiles { if let a = info(for: p, directory: known) { out[p.id] = a } }
        return out
    }
}
