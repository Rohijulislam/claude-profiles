import AppKit
import Foundation
import SwiftUI

/// A profile's color: one of the named palette colors, or any custom color
/// stored as "#RRGGBB". It tints Claude's icon by rotating its hue (and, for
/// custom colors, scaling saturation and brightness) toward the chosen color.
struct ProfileColor: Hashable, Identifiable {
    let rawValue: String

    var id: String { rawValue }

    private init(unchecked raw: String) { rawValue = raw }

    /// Accepts a palette name (any case) or "#RRGGBB".
    init?(rawValue: String) {
        let raw = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ProfileColor.named[raw] != nil {
            self.rawValue = raw
        } else if raw.hasPrefix("#"), raw.count == 7, UInt32(raw.dropFirst(), radix: 16) != nil {
            self.rawValue = raw.uppercased()
        } else {
            return nil
        }
    }

    /// Palette, in picker order. `hue` rotates Claude's orange icon; `sat`
    /// multiplies saturation and `bright` shifts brightness (for deep, muted
    /// and gray tints); `r g b` is the swatch, sampled from the tinted icon.
    private typealias Tint = (name: String, hue: Double, sat: Double, bright: Double, r: Double, g: Double, b: Double)
    private static let tints: [Tint] = [
        ("red", -10, 1.4, -0.08, 0.86, 0.20, 0.24),
        ("coral", -12, 1, 0, 0.86, 0.34, 0.32),      // the old "red": pinkish next to true red
        ("orange", 0, 1, 0, 0.85, 0.47, 0.34),
        ("amber", 22, 1, 0, 0.80, 0.51, 0.14),
        ("yellow", 40, 1, 0, 0.80, 0.63, 0.25),
        ("lime", 72, 1, 0, 0.54, 0.63, 0.14),
        ("green", 110, 1, 0, 0.36, 0.69, 0.42),
        ("mint", 138, 0.85, 0.06, 0.24, 0.71, 0.52),
        ("teal", 160, 1, 0, 0.27, 0.65, 0.62),
        ("cyan", 182, 1, 0, 0.14, 0.66, 0.72),
        ("blue", 200, 1, 0, 0.33, 0.56, 0.83),
        ("navy", 218, 1.1, -0.16, 0.13, 0.36, 0.72),
        ("indigo", 236, 1, -0.06, 0.36, 0.44, 0.86),
        ("purple", 250, 1, 0, 0.62, 0.47, 0.83),
        ("magenta", 282, 1, 0, 0.76, 0.45, 0.83),
        ("pink", 310, 1, 0, 0.83, 0.42, 0.62),
        ("rose", 335, 0.85, 0.05, 0.86, 0.50, 0.63),
        ("brown", 18, 0.55, -0.16, 0.60, 0.35, 0.18),
        ("slate", 205, 0.3, -0.08, 0.38, 0.52, 0.61),
        ("graphite", 0, 0, -0.16, 0.42, 0.42, 0.42),
    ]
    private static let named: [String: Tint] = Dictionary(uniqueKeysWithValues: tints.map { ($0.name, $0) })

    static let orange = ProfileColor(unchecked: "orange")
    static let red = ProfileColor(unchecked: "red")
    static let yellow = ProfileColor(unchecked: "yellow")
    static let green = ProfileColor(unchecked: "green")
    static let teal = ProfileColor(unchecked: "teal")
    static let blue = ProfileColor(unchecked: "blue")
    static let purple = ProfileColor(unchecked: "purple")
    static let pink = ProfileColor(unchecked: "pink")

    static let palette: [ProfileColor] = tints.map { ProfileColor(unchecked: $0.name) }

    static func named(_ name: String?) -> ProfileColor {
        name.flatMap { ProfileColor(rawValue: $0) } ?? .orange
    }

    static func custom(_ color: NSColor) -> ProfileColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        let hex = String(format: "#%02X%02X%02X",
                         Int((min(1, max(0, c.redComponent)) * 255).rounded()),
                         Int((min(1, max(0, c.greenComponent)) * 255).rounded()),
                         Int((min(1, max(0, c.blueComponent)) * 255).rounded()))
        return ProfileColor(unchecked: hex)
    }

    var isCustom: Bool { rawValue.hasPrefix("#") }
    var title: String { isCustom ? rawValue : rawValue.capitalized }

    var nsColor: NSColor {
        if let n = ProfileColor.named[rawValue] {
            return NSColor(srgbRed: n.r, green: n.g, blue: n.b, alpha: 1)
        }
        let v = UInt32(rawValue.dropFirst(), radix: 16) ?? 0
        return NSColor(srgbRed: Double((v >> 16) & 0xFF) / 255,
                       green: Double((v >> 8) & 0xFF) / 255,
                       blue: Double(v & 0xFF) / 255, alpha: 1)
    }

    var swatch: Color { Color(nsColor: nsColor) }

    private var hsb: (h: Double, s: Double, b: Double) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (nsColor.usingColorSpace(.sRGB) ?? nsColor).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (Double(h), Double(s), Double(b))
    }

    /// Hue rotation in degrees, relative to Claude's own orange.
    var hue: Double {
        if let n = ProfileColor.named[rawValue] { return n.hue }
        var deg = hsb.h * 360 - 15
        if deg > 180 { deg -= 360 }
        if deg < -180 { deg += 360 }
        return deg
    }

    /// Saturation multiplier and brightness offset.
    var adjustments: (saturation: Double, brightness: Double) {
        if let n = ProfileColor.named[rawValue] { return (n.sat, n.bright) }
        guard isCustom else { return (1, 0) }
        let c = hsb
        return (min(1.6, max(0, c.s / 0.6)), max(-0.45, min(0.2, (c.b - 0.85) * 0.6)))
    }
}

/// What the marker file holds. An empty marker (as `cdp add` writes) is valid:
/// every field falls back to a default.
struct ProfileMeta: Codable, Equatable {
    var displayName: String?
    var color: String?
    var note: String?
    var type: String?
    var createdAt: Date?
    var lastUsed: Date?
    /// "shared" or "separate" (see ClaudeCodeHome).
    var claudeCode: String?
}

/// Where a profile's Claude Code (the Code tab) keeps its sessions, prompt
/// history and settings. Claude Desktop uses CLAUDE_CONFIG_DIR when it's set
/// and ~/.claude when it isn't, so every way of opening a profile (this app,
/// Spotlight, cdp, a plain `open --args --user-data-dir=…`) has to agree, or
/// the sessions made one way are missing the other way.
enum ClaudeCodeHome: String, Codable, CaseIterable, Identifiable {
    /// ~/.claude, like the main install: what a plain `open -n … --user-data-dir=…` gives.
    case shared
    /// The profile's own claude-config folder.
    case separate

    var id: String { rawValue }
    var title: String { self == .shared ? "Shared with your main Claude" : "Separate for this profile" }
    var detail: String {
        self == .shared
            ? "Code sessions, prompt history and Claude Code settings live in ~/.claude, the same as opening this profile from Terminal with --user-data-dir. Each profile still lists only its own sessions."
            : "Code sessions, prompt history and Claude Code settings stay in this profile's own folder. Open it only from Claude Profiles, Spotlight or cdp, which set CLAUDE_CONFIG_DIR."
    }
}

struct Profile: Identifiable, Hashable {
    static let defaultID = "__default__"

    /// Folder suffix: Claude-<slug>. Empty for the default install.
    let slug: String
    var displayName: String
    var color: ProfileColor
    var note: String
    var typeID: String?
    var createdAt: Date?
    var lastUsed: Date?
    let dataDir: URL
    let isDefault: Bool
    var claudeCode: ClaudeCodeHome = .shared

    var id: String { isDefault ? Profile.defaultID : slug }

    /// CLAUDE_CONFIG_DIR to open this profile with, if any.
    var claudeConfigDir: URL? { !isDefault && claudeCode == .separate ? Paths.configDir(slug) : nil }

    static var main: Profile {
        Profile(slug: "", displayName: "Default", color: .orange,
                note: "Your main Claude install", typeID: nil, createdAt: nil,
                lastUsed: UserDefaults.standard.object(forKey: ProfileService.defaultLastUsedKey) as? Date,
                dataDir: Paths.defaultDataDir, isDefault: true)
    }
}
