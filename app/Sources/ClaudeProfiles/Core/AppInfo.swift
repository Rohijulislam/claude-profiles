import Foundation

/// Fixed app identity. Profile types live in TypeStore; there is no other
/// configuration file.
enum AppInfo {
    static let productName = "Claude Profiles"
    static let tagline = "Separate Claude accounts, side by side"
    /// Spotlight launchers are named "<prefix> <Profile>", e.g. "Claude Work".
    static let launcherPrefix = "Claude"
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
}
