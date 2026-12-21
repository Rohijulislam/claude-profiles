import AppKit
import Foundation

/// Every location the app reads or writes. The layout matches the `cdp` CLI
/// that ships next to this app, so profiles made by either tool show up in both:
///
///   ~/Library/Application Support/Claude-<slug>/          profile data (Electron userData)
///   ~/Library/Application Support/Claude-<slug>/.cdp-profile   marker + metadata (JSON)
///   ~/Library/Application Support/Claude-<slug>/claude-config/  CLAUDE_CONFIG_DIR (Code tab)
///   ~/Library/Application Support/claude-profiles/apps/Claude-<slug>.app   APFS clone of Claude.app
///   ~/Applications/Claude <Name>.app                       Spotlight launcher
enum Paths {
    static let fm = FileManager.default
    static let home = fm.homeDirectoryForCurrentUser
    static let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)
    static let toolDir = appSupport.appendingPathComponent("claude-profiles", isDirectory: true)
    static let clonesDir = toolDir.appendingPathComponent("apps", isDirectory: true)
    static let launchersDir = home.appendingPathComponent("Applications", isDirectory: true)
    static let defaultDataDir = appSupport.appendingPathComponent("Claude", isDirectory: true)

    static let marker = ".cdp-profile"
    static let legacyColorFile = ".cdp-color"
    static let dataPrefix = "Claude-"
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    static let claudeAppOverrideKey = "claudeAppPath"

    static func dataDir(_ slug: String) -> URL {
        appSupport.appendingPathComponent(dataPrefix + slug, isDirectory: true)
    }

    static func configDir(_ slug: String) -> URL {
        dataDir(slug).appendingPathComponent("claude-config", isDirectory: true)
    }

    /// The Claude Code folder a profile's Code tab uses: its own folder when
    /// it keeps Claude Code separate, otherwise ~/.claude.
    static func claudeCodeDir(_ profile: Profile) -> URL {
        profile.claudeConfigDir ?? home.appendingPathComponent(".claude", isDirectory: true)
    }

    static func clone(_ slug: String) -> URL {
        clonesDir.appendingPathComponent("\(dataPrefix)\(slug).app", isDirectory: true)
    }

    /// The installed Claude Desktop that clones are made from. Never a clone itself.
    static var claudeApp: URL? {
        var candidates: [String] = []
        if let custom = UserDefaults.standard.string(forKey: claudeAppOverrideKey), !custom.isEmpty {
            candidates.append(custom)
        }
        candidates += ["/Applications/Claude.app", home.path + "/Applications/Claude.app"]
        for c in candidates where fm.fileExists(atPath: c + "/Contents/Info.plist") {
            return URL(fileURLWithPath: c, isDirectory: true)
        }
        if let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID),
           !isClone(found.path) {
            return found
        }
        return nil
    }

    static func isClone(_ bundlePath: String) -> Bool {
        normalized(bundlePath).hasPrefix(normalized(clonesDir.path) + "/")
    }

    /// Path without a trailing slash, symlinks left alone (ps shows paths as typed).
    static func normalized(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// The manager binary, used by Spotlight launchers and the CLI hint.
    static var executable: String {
        Bundle.main.executablePath ?? CommandLine.arguments[0]
    }

    static var isRunningFromBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }
}

/// CFBundleShortVersionString, read fresh each time (Bundle(path:) caches and
/// would miss a clone that was replaced on disk).
func bundleVersion(_ app: URL) -> String? {
    guard let dict = NSDictionary(contentsOfFile: app.appendingPathComponent("Contents/Info.plist").path) else {
        return nil
    }
    return dict["CFBundleShortVersionString"] as? String
}

/// True when `a` is strictly older than `b`, comparing dotted numbers.
func versionLessThan(_ a: String, _ b: String) -> Bool {
    if a == b { return false }
    let pa = a.split(separator: ".").map { Int($0) ?? 0 }
    let pb = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(pa.count, pb.count) {
        let x = i < pa.count ? pa[i] : 0
        let y = i < pb.count ? pb[i] : 0
        if x != y { return x < y }
    }
    return false
}
