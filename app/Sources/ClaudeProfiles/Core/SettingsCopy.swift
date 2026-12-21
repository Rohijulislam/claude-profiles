import Foundation

/// Starts a new profile with another profile's setup: Claude Desktop's MCP
/// servers, preferences and extensions, and Claude Code's settings, memory
/// (CLAUDE.md), agents, commands, skills and plugins. Never the sign-in,
/// chats or history. Copies are APFS clones, so they take no extra space.
enum SettingsCopy {
    struct Item: Equatable {
        let label: String
        let source: URL
        let destination: URL
    }

    /// Desktop app files, relative to the data folder.
    static let desktopItems = [
        ("MCP servers & preferences", "claude_desktop_config.json"),
        ("Extensions", "Claude Extensions"),
        ("Extension settings", "Claude Extensions Settings"),
    ]

    /// Claude Code files and folders, relative to its config folder.
    static let codeItems = ["settings.json", "settings.local.json", "agents", "commands", "output-styles", "skills", "plugins"]

    static func codeConfig(for profile: Profile) -> URL { Paths.claudeCodeDir(profile) }

    /// What would be copied from `source` into a profile using these folders.
    /// No `code` folder (a profile sharing ~/.claude) copies Desktop settings only.
    static func items(from source: Profile, toData data: URL, toCode code: URL?) -> [Item] {
        items(fromData: source.dataDir, fromCode: codeConfig(for: source), toData: data, toCode: code)
    }

    static func items(fromData sourceData: URL, fromCode codeRoot: URL, toData data: URL, toCode code: URL?) -> [Item] {
        let fm = FileManager.default
        var out: [Item] = []
        for (label, name) in desktopItems {
            let src = sourceData.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                out.append(Item(label: label, source: src, destination: data.appendingPathComponent(name)))
            }
        }
        guard let code, Paths.normalized(code.path) != Paths.normalized(codeRoot.path) else { return out }
        var names = codeItems
        // Top-level memory files: CLAUDE.md and the files it imports.
        let md = ((try? fm.contentsOfDirectory(atPath: codeRoot.path)) ?? []).filter { $0.hasSuffix(".md") }.sorted()
        names.insert(contentsOf: md, at: 0)
        for name in names {
            let src = codeRoot.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                out.append(Item(label: "Claude Code \(name)", source: src, destination: code.appendingPathComponent(name)))
            }
        }
        return out
    }

    /// Copies what isn't there yet; never overwrites. Returns what was copied.
    @discardableResult
    static func copy(_ items: [Item]) throws -> [Item] {
        let fm = FileManager.default
        var done: [Item] = []
        for item in items where !fm.fileExists(atPath: item.destination.path) {
            try fm.createDirectory(at: item.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: item.source, to: item.destination)   // APFS clone
            done.append(item)
        }
        return done
    }

    /// One line for the editor: "MCP servers, CLAUDE.md, settings, plugins…".
    static func summary(from source: Profile) -> String {
        let items = items(from: source, toData: URL(fileURLWithPath: "/tmp/x"), toCode: URL(fileURLWithPath: "/tmp/y"))
        guard !items.isEmpty else { return "Nothing to copy yet: that profile has default settings." }
        let names = items.map { item -> String in
            let n = item.source.lastPathComponent
            switch n {
            case "claude_desktop_config.json": return "MCP servers & preferences"
            case "Claude Extensions": return "extensions"
            case "Claude Extensions Settings": return "extension settings"
            case "settings.json": return "Code settings"
            case "settings.local.json": return "local permissions"
            default: return n
            }
        }
        return names.joined(separator: ", ")
    }
}
