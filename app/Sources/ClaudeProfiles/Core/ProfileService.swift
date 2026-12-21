import AppKit
import Foundation

/// Every profile operation, shared by the window, the menu bar, the Spotlight
/// launchers and the command line. Synchronous and thread-agnostic: the UI
/// calls it off the main thread.
///
/// Profiles are discovered from disk on every call. A folder is a profile when
/// it is named Claude-<slug> and holds the marker file, the same rule the
/// `cdp` CLI uses, so nothing has to be kept in sync.
enum ProfileService {
    static let lastLaunchedKey = "lastLaunchedProfile"
    static let defaultLastUsedKey = "defaultProfileLastUsed"
    private static let fm = FileManager.default

    // MARK: Discovery

    static func loadProfiles() -> [Profile] {
        var list: [Profile] = []
        let entries = (try? fm.contentsOfDirectory(atPath: Paths.appSupport.path)) ?? []
        for entry in entries where entry.hasPrefix(Paths.dataPrefix) {
            let slug = String(entry.dropFirst(Paths.dataPrefix.count))
            let dir = Paths.dataDir(slug)
            guard isValidSlug(slug),
                  fm.fileExists(atPath: dir.appendingPathComponent(Paths.marker).path) else { continue }
            var meta = readMeta(slug)
            let home = claudeCodeHome(slug, meta)
            if meta.claudeCode == nil {
                // Settle it once, in the marker, so cdp reads the same answer.
                meta.claudeCode = home.rawValue
                try? writeMeta(slug, meta)
            }
            list.append(Profile(slug: slug,
                                displayName: meta.displayName ?? slug,
                                color: ProfileColor.named(meta.color ?? legacyColor(slug)),
                                note: meta.note ?? "",
                                typeID: meta.type,
                                createdAt: meta.createdAt,
                                lastUsed: meta.lastUsed,
                                dataDir: dir,
                                isDefault: false,
                                claudeCode: home))
        }
        list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return ProfileOrder.apply([Profile.main] + list)
    }

    /// Claude-<slug> folders that look like Claude data but carry no marker,
    /// e.g. made by hand with `--user-data-dir`. They can be adopted as-is.
    /// "-3p" folders are Claude's own companion folders, never profiles.
    static func unmanagedFolders() -> [String] {
        let entries = (try? fm.contentsOfDirectory(atPath: Paths.appSupport.path)) ?? []
        return entries.compactMap { entry -> String? in
            guard entry.hasPrefix(Paths.dataPrefix) else { return nil }
            let slug = String(entry.dropFirst(Paths.dataPrefix.count))
            guard isValidSlug(slug), slug != "3p", !slug.hasSuffix("-3p") else { return nil }
            let dir = Paths.dataDir(slug)
            guard !fm.fileExists(atPath: dir.appendingPathComponent(Paths.marker).path) else { return nil }
            let looksLikeClaude = ["Preferences", "Cookies", "Local Storage", "config.json"].contains {
                fm.fileExists(atPath: dir.appendingPathComponent($0).path)
            }
            return looksLikeClaude ? slug : nil
        }.sorted()
    }

    static func find(_ query: String, in profiles: [Profile]? = nil) -> Profile? {
        let all = profiles ?? loadProfiles()
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.caseInsensitiveCompare("default") == .orderedSame { return all.first(where: \.isDefault) }
        return all.first { !$0.isDefault && $0.slug.caseInsensitiveCompare(q) == .orderedSame }
            ?? all.first { !$0.isDefault && $0.displayName.caseInsensitiveCompare(q) == .orderedSame }
            ?? all.first { !$0.isDefault && $0.slug.caseInsensitiveCompare(slugify(q)) == .orderedSame }
    }

    // MARK: Metadata

    /// The profile's Claude Code folder. Profiles from before this setting
    /// keep whichever folder actually holds their sessions: separate only if
    /// its own folder has any.
    static func claudeCodeHome(_ slug: String, _ meta: ProfileMeta) -> ClaudeCodeHome {
        if let set = meta.claudeCode.flatMap(ClaudeCodeHome.init(rawValue:)) { return set }
        return hasOwnSessions(slug) ? .separate : .shared
    }

    static func hasOwnSessions(_ slug: String) -> Bool {
        hasSessions(in: Paths.configDir(slug).appendingPathComponent("projects"))
    }

    /// Any Claude Code transcript (<project>/<id>.jsonl) under a projects folder.
    static func hasSessions(in projects: URL) -> Bool {
        guard let folders = try? fm.contentsOfDirectory(atPath: projects.path) else { return false }
        return folders.contains { folder in
            ((try? fm.contentsOfDirectory(atPath: projects.appendingPathComponent(folder).path)) ?? [])
                .contains { $0.hasSuffix(".jsonl") }
        }
    }

    static func setClaudeCode(_ profile: Profile, _ home: ClaudeCodeHome) throws {
        guard !profile.isDefault else { return }
        var meta = readMeta(profile.slug)
        meta.claudeCode = home.rawValue
        try writeMeta(profile.slug, meta)
        if home == .separate { try fm.createDirectory(at: Paths.configDir(profile.slug), withIntermediateDirectories: true) }
    }

    static func readMeta(_ slug: String) -> ProfileMeta {
        let url = Paths.dataDir(slug).appendingPathComponent(Paths.marker)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return ProfileMeta() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ProfileMeta.self, from: data)) ?? ProfileMeta()
    }

    static func writeMeta(_ slug: String, _ meta: ProfileMeta) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let url = Paths.dataDir(slug).appendingPathComponent(Paths.marker)
        try encoder.encode(meta).write(to: url, options: .atomic)
        // Keep the reference tool's color file in step for anyone mixing tools.
        if let c = meta.color {
            try? (c + "\n").write(to: Paths.dataDir(slug).appendingPathComponent(Paths.legacyColorFile),
                                  atomically: true, encoding: .utf8)
        }
    }

    private static func legacyColor(_ slug: String) -> String? {
        try? String(contentsOf: Paths.dataDir(slug).appendingPathComponent(Paths.legacyColorFile), encoding: .utf8)
    }

    // MARK: Names

    /// "Client Acme" -> "Client-Acme". Folder-safe ASCII, as the CLI requires.
    static func slugify(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
        var out = ""
        var lastDash = false
        for ch in folded {
            if ch.isASCII, ch.isLetter || ch.isNumber || ch == "_" {
                out.append(ch); lastDash = false
            } else if !lastDash, !out.isEmpty {
                out.append("-"); lastDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return String(out.prefix(40))
    }

    static func isValidSlug(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    // MARK: Create, edit, remove

    /// Creates a profile, or adopts an existing unmarked Claude-<slug> folder
    /// with the same name (its login and chats are kept).
    @discardableResult
    static func create(name: String, color: ProfileColor, note: String, typeID: String? = nil,
                       claudeCode: ClaudeCodeHome = .shared) throws -> Profile {
        let display = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = slugify(display)
        guard !display.isEmpty, !slug.isEmpty else {
            throw AppError("Give the profile a name with at least one letter or number.")
        }
        guard slug.caseInsensitiveCompare("default") != .orderedSame else {
            throw AppError("“Default” is reserved for your main Claude install.")
        }
        let existing = loadProfiles().filter { !$0.isDefault }
        if existing.contains(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
            throw AppError("A profile called “\(slug)” already exists.")
        }
        let dir = Paths.dataDir(slug)
        try fm.createDirectory(at: Paths.configDir(slug), withIntermediateDirectories: true)
        var meta = readMeta(slug)
        meta.displayName = display
        meta.color = color.rawValue
        meta.note = note.isEmpty ? nil : note
        meta.type = typeID
        meta.createdAt = meta.createdAt ?? Date()
        meta.claudeCode = meta.claudeCode ?? claudeCode.rawValue
        try writeMeta(slug, meta)
        return Profile(slug: slug, displayName: display, color: color, note: note, typeID: typeID,
                       createdAt: meta.createdAt, lastUsed: meta.lastUsed, dataDir: dir, isDefault: false,
                       claudeCode: ClaudeCodeHome(rawValue: meta.claudeCode ?? "") ?? claudeCode)
    }

    static func adopt(slug: String, color: ProfileColor? = nil, typeID: String? = nil) throws {
        guard isValidSlug(slug), fm.fileExists(atPath: Paths.dataDir(slug).path) else {
            throw AppError("No folder named \(Paths.dataPrefix)\(slug).")
        }
        try fm.createDirectory(at: Paths.configDir(slug), withIntermediateDirectories: true)
        var meta = readMeta(slug)
        meta.displayName = meta.displayName ?? slug
        meta.color = color?.rawValue ?? meta.color
            ?? legacyColor(slug)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ProfileColor.orange.rawValue
        meta.type = typeID ?? meta.type
        meta.createdAt = meta.createdAt ?? Date()
        try writeMeta(slug, meta)
    }

    static func update(_ profile: Profile, displayName: String, color: ProfileColor, note: String,
                       typeID: String?) throws {
        guard !profile.isDefault else { return }
        let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !display.isEmpty else { throw AppError("The name can't be empty.") }
        var meta = readMeta(profile.slug)
        meta.displayName = display
        meta.color = color.rawValue
        meta.note = note.isEmpty ? nil : note
        meta.type = typeID
        try writeMeta(profile.slug, meta)
        if color != profile.color, fm.fileExists(atPath: Paths.clone(profile.slug).path) {
            IconFactory.apply(color, to: Paths.clone(profile.slug))
        }
    }

    /// Removes the app copy and launcher. With `deleteData`, the data folder
    /// goes to the Trash (recoverable); without, only the marker is removed and
    /// the folder can be adopted again later.
    static func remove(_ profile: Profile, deleteData: Bool) throws {
        guard !profile.isDefault else { throw AppError("The default Claude install can't be removed here.") }
        if ProcessScanner.snapshot(for: [profile]).pids[profile.id] != nil {
            throw AppError("“\(profile.displayName)” is running. Quit it first.")
        }
        try CloneManager.remove(slug: profile.slug)
        Launchers.remove(slug: profile.slug)
        if deleteData {
            try fm.trashItem(at: profile.dataDir, resultingItemURL: nil)
        } else {
            try? fm.removeItem(at: profile.dataDir.appendingPathComponent(Paths.marker))
        }
    }

    // MARK: Launch, focus, quit

    enum LaunchResult { case launched, focused }

    /// The single launch path. Focuses a running instance; otherwise starts the
    /// profile's clone with BOTH its --user-data-dir and CLAUDE_CONFIG_DIR. It
    /// never starts a clone without them: that would open the default account.
    @discardableResult
    static func launch(_ profile: Profile, extraArguments: [String] = [], opening url: URL? = nil) throws -> LaunchResult {
        let snap = ProcessScanner.snapshot(for: loadProfiles())
        if let pid = snap.pids[profile.id] {
            focus(pid: pid, bundlePath: snap.bundles[profile.id])
            markUsed(profile)
            return .focused
        }
        UserDefaults.standard.set(profile.id, forKey: lastLaunchedKey)
        markUsed(profile)

        if profile.isDefault {
            guard let app = Paths.claudeApp else { throw AppError("Claude Desktop is not installed.") }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.arguments = extraArguments
            // Always a new instance: Default isn't running (checked above), and
            // a profile opened from Terminal with `open -n Claude.app --args
            // --user-data-dir=…` runs from this same bundle. Without a new
            // instance macOS would just bring that profile forward.
            cfg.createsNewApplicationInstance = true
            try openAndWait(app, cfg, url: url)
            return .launched
        }

        // A bare relaunch of this clone (after an update) is running on the
        // default account. Quit it before touching the bundle.
        for stray in snap.strays where stray.slug == profile.slug {
            terminate(pid: stray.pid, timeout: 15)
        }

        let clone = try CloneManager.ensureClone(slug: profile.slug, color: profile.color)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.activates = true
        cfg.arguments = ["--user-data-dir=\(profile.dataDir.path)"] + extraArguments
        // Only a profile that keeps Claude Code separate gets its own folder;
        // a shared one uses ~/.claude, exactly as a Terminal launch does.
        if let config = profile.claudeConfigDir {
            try fm.createDirectory(at: config, withIntermediateDirectories: true)
            cfg.environment = ["CLAUDE_CONFIG_DIR": config.path]
        }
        try openAndWait(clone, cfg, url: url)
        return .launched
    }

    static func markUsed(_ profile: Profile) {
        if profile.isDefault {
            UserDefaults.standard.set(Date(), forKey: defaultLastUsedKey)
        } else {
            var meta = readMeta(profile.slug)
            meta.lastUsed = Date()
            try? writeMeta(profile.slug, meta)
        }
    }

    /// Starts the app and, with a URL, delivers it the way a browser does
    /// (an open-URL event to the new instance).
    private static func openAndWait(_ app: URL, _ cfg: NSWorkspace.OpenConfiguration, url: URL? = nil) throws {
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        let finish: (NSRunningApplication?, Error?) -> Void = { _, error in
            failure = error
            done.signal()
        }
        if let url {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: cfg, completionHandler: finish)
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: cfg, completionHandler: finish)
        }
        if done.wait(timeout: .now() + 60) == .timedOut {
            throw AppError("Claude took too long to start.")
        }
        if let failure { throw failure }
    }

    /// Raises a running instance. When activation is refused (macOS 14 only
    /// lets the active app hand focus over), asks LaunchServices to reopen the
    /// bundle, but only when exactly one running Claude uses that bundle (a
    /// clone always qualifies), so this never starts or raises the wrong account.
    static func focus(pid: pid_t, bundlePath: String?) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        // NSApp is nil in command-line mode; there is no focus to hand over then.
        if #available(macOS 14.0, *), let me = NSApp, me.isActive {
            me.yieldActivation(to: app)
        }
        let ok = app.activate(options: [.activateAllWindows])
        if !ok || !app.isActive, let bundle = bundlePath,
           ProcessScanner.scan().filter({ $0.bundlePath == bundle }).count == 1 {
            _ = try? shell("/usr/bin/open", ["-a", bundle])
        }
    }

    static func quit(_ profile: Profile) {
        guard let pid = ProcessScanner.snapshot(for: [profile]).pids[profile.id] else { return }
        NSRunningApplication(processIdentifier: pid)?.terminate()
    }

    /// Asks a profile to quit and waits for it, never forcing it: a Claude
    /// that is still busy (an unsaved prompt, a running task) gets to say no.
    /// True once it's gone.
    static func quitAndWait(_ profile: Profile, timeout: TimeInterval = 30) -> Bool {
        guard let pid = ProcessScanner.snapshot(for: [profile]).pids[profile.id] else { return true }
        NSRunningApplication(processIdentifier: pid)?.terminate()
        let deadline = Date().addingTimeInterval(timeout)
        while ProcessScanner.isAlive(pid) && Date() < deadline { usleep(250_000) }
        return !ProcessScanner.isAlive(pid)
    }

    /// Asks a process to quit, waits, then forces it.
    static func terminate(pid: pid_t, timeout: TimeInterval) {
        if let app = NSRunningApplication(processIdentifier: pid) { app.terminate() } else { kill(pid, SIGTERM) }
        let deadline = Date().addingTimeInterval(timeout)
        while ProcessScanner.isAlive(pid) && Date() < deadline { usleep(250_000) }
        if ProcessScanner.isAlive(pid) { kill(pid, SIGKILL); usleep(500_000) }
    }

    /// Quits a clone that came back without its profile and relaunches it
    /// properly. Only ever touches processes running from our clones folder.
    static func rehome(_ stray: Stray) throws {
        guard let profile = loadProfiles().first(where: { $0.slug == stray.slug }) else { return }
        terminate(pid: stray.pid, timeout: 15)
        usleep(800_000)
        try launch(profile)
    }

    // MARK: Links

    /// Delivers a claude:// link (sign-in, "Open in Claude") to one profile.
    ///
    /// Running: an open-URL Apple event addressed to that exact process, so a
    /// profile sharing the same Claude.app can never receive it. (Starting the
    /// binary again with the link doesn't work: Claude has no per-folder
    /// single-instance lock and would open a second copy on the same data.)
    /// Not running: launch the profile with the link.
    static func open(_ url: URL, in profile: Profile) throws {
        let snap = ProcessScanner.snapshot(for: loadProfiles())
        guard let pid = snap.pids[profile.id] else {
            try launch(profile, opening: url)
            return
        }
        try sendURL(url, to: pid, name: profile.displayName)
        UserDefaults.standard.set(profile.id, forKey: lastLaunchedKey)
        markUsed(profile)
        focus(pid: pid, bundlePath: snap.bundles[profile.id])
    }

    static func sendURL(_ url: URL, to pid: pid_t, name: String) throws {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kInternetEventClass),
            eventID: AEEventID(kAEGetURL),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: url.absoluteString), forKeyword: keyDirectObject)
        do {
            _ = try event.sendEvent(options: [.noReply], timeout: 15)
        } catch {
            let code = (error as NSError).code
            if code == -1743 {  // errAEEventNotPermitted
                throw AppError("macOS blocked handing the link to \(name). Allow Claude Profiles to control Claude in System Settings › Privacy & Security › Automation, then open the link again.")
            }
            throw AppError("Couldn't hand the link to \(name) (\(code)).")
        }
    }
}
