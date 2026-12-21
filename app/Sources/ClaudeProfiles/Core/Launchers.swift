import AppKit
import Foundation

/// One tiny app per profile in ~/Applications ("Claude Work.app"), so a
/// profile opens from Spotlight, Launchpad or the Dock. The launcher is a
/// shell script that hands off to this app's command-line mode, which goes
/// through LaunchServices; the launcher itself never becomes Claude's parent.
enum Launchers {
    static let infoKey = "ClaudeProfilesLauncherSlug"
    static let enabledKey = "spotlightLaunchers"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func url(for profile: Profile) -> URL {
        let prefix = AppInfo.launcherPrefix
        let safe = profile.displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return Paths.launchersDir.appendingPathComponent("\(prefix) \(safe).app", isDirectory: true)
    }

    /// Launchers this app made, found by the key in their Info.plist.
    static func installed() -> [(url: URL, slug: String)] {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: Paths.launchersDir, includingPropertiesForKeys: nil)) ?? []
        return entries.compactMap { url in
            guard url.pathExtension == "app",
                  let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let slug = info[infoKey] as? String else { return nil }
            return (url, slug)
        }
    }

    /// Makes the launchers match the profiles: creates missing ones, rebuilds
    /// renamed or stale ones, removes those for deleted profiles.
    static func sync(_ profiles: [Profile]) {
        let wanted = profiles.filter { !$0.isDefault }
        let existing = installed()
        if !enabled || !Paths.isRunningFromBundle {
            if !enabled { existing.forEach { try? FileManager.default.removeItem(at: $0.url) } }
            return
        }
        for item in existing {
            let profile = wanted.first { $0.slug == item.slug }
            if profile == nil || url(for: profile!) != item.url {
                try? FileManager.default.removeItem(at: item.url)
            }
        }
        for p in wanted where needsBuild(p) {
            try? install(p)
        }
    }

    static func remove(slug: String) {
        for item in installed() where item.slug == slug {
            try? FileManager.default.removeItem(at: item.url)
        }
    }

    static func removeAll() {
        installed().forEach { try? FileManager.default.removeItem(at: $0.url) }
    }

    private static func needsBuild(_ p: Profile) -> Bool {
        let app = url(for: p)
        guard let current = try? String(contentsOf: app.appendingPathComponent("Contents/MacOS/launch"), encoding: .utf8)
        else { return true }
        let colorStamp = (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/color"), encoding: .utf8)) ?? ""
        return current != script(for: p) || colorStamp != p.color.rawValue
    }

    private static func quoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func script(for p: Profile) -> String {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.claude-profiles"
        return """
        #!/bin/sh
        # Made by \(AppInfo.productName). Rebuilt automatically; edits are overwritten.
        MANAGER=\(quoted(Paths.executable))
        if [ -x "$MANAGER" ]; then
          exec "$MANAGER" launch \(quoted(p.slug))
        fi
        exec /usr/bin/open -b \(quoted(bundleID)) "claudeprofiles://launch/\(p.slug)"

        """
    }

    static func install(_ p: Profile) throws {
        let fm = FileManager.default
        let app = url(for: p)
        try? fm.removeItem(at: app)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)

        let exe = macOS.appendingPathComponent("launch")
        try script(for: p).write(to: exe, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        try p.color.rawValue.write(to: resources.appendingPathComponent("color"), atomically: true, encoding: .utf8)

        let baseID = Bundle.main.bundleIdentifier ?? "com.claude-profiles"
        let info: [String: Any] = [
            "CFBundleExecutable": "launch",
            "CFBundleIdentifier": "\(baseID).launcher.\(p.slug)",
            "CFBundleName": app.deletingPathExtension().lastPathComponent,
            "CFBundleDisplayName": app.deletingPathExtension().lastPathComponent,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "LSUIElement": true,
            "LSMinimumSystemVersion": "13.0",
            infoKey: p.slug,
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))

        _ = try? shell("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        // Always set an icon: orange gets Claude's own, so the launcher doesn't
        // show a blank script icon.
        NSWorkspace.shared.setIcon(IconFactory.icon(for: p.color, size: 1024), forFile: app.path, options: [])
        _ = try? shell("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                       ["-f", app.path])
    }
}
