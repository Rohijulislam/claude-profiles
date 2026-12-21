import AppKit
import Foundation

/// Sign-in by email link, Google or SSO ends with the browser opening a
/// claude:// link (claude://claude.ai/magic-link#…), and macOS hands it to
/// whichever Claude registered last, often the wrong profile. When routing is
/// on, this app takes the claude:// scheme and asks which profile the link is
/// for (see LinkPicker).
///
/// Claude re-claims the scheme each time it starts, so the store re-asserts it
/// a few seconds after every launch and on its periodic check.
enum LinkRouter {
    static let enabledKey = "routeClaudeLinks"
    private static let probe = URL(string: "claude://probe")!

    /// On unless turned off: without it, sign-in links pick a profile at random.
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var isClaimed: Bool {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return false }
        return Paths.normalized(handler.path) == Paths.normalized(Bundle.main.bundleURL.path)
    }

    static func claim() {
        guard Paths.isRunningFromBundle, !isClaimed else { return }
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "claude") { _ in }
    }

    /// Gives the scheme back to the installed Claude.
    static func release() {
        guard let claude = Paths.claudeApp else { return }
        NSWorkspace.shared.setDefaultApplication(at: claude, toOpenURLsWithScheme: "claude") { _ in }
    }

    /// The profile a link most likely belongs to.
    ///
    /// Sign-in links: a running profile that is signed out is the one waiting
    /// for this link (most recently used first), then any signed-out profile,
    /// then the last one launched. Other links: the last one launched if it is
    /// running, else the most recently used running one.
    static func suggest(for kind: LinkKind, profiles: [Profile], running: Set<String>,
                        signedOut: Set<String>, lastLaunched: String?) -> String? {
        let recent = profiles.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        func last(where ok: (Profile) -> Bool) -> String? {
            if let id = lastLaunched, let p = profiles.first(where: { $0.id == id }), ok(p) { return id }
            return recent.first(where: ok)?.id
        }
        if kind.isSignIn {
            return last { running.contains($0.id) && signedOut.contains($0.id) }
                ?? last { signedOut.contains($0.id) }
                ?? last { _ in true }
        }
        return last { running.contains($0.id) } ?? last { _ in true }
    }
}

/// What a claude:// link is for, judged from its path only.
enum LinkKind: Equatable {
    case magicLink
    case sso
    case signIn
    case other

    init(_ url: URL) {
        let path = url.path.lowercased()
        let first = path.split(separator: "/").first.map(String.init) ?? ""
        switch first {
        case "magic-link": self = .magicLink
        case "sso-callback": self = .sso
        case "login", "google-auth": self = .signIn
        default: self = .other
        }
    }

    var isSignIn: Bool { self != .other }

    var title: String {
        isSignIn ? "Finish signing in" : "Open Claude link"
    }

    var subtitle: String {
        switch self {
        case .magicLink: return "This is the sign-in link from your email. Pick the profile you're signing in to."
        case .sso: return "Your single sign-on finished. Pick the profile you're signing in to."
        case .signIn: return "This link signs you in to Claude. Pick the profile it's for."
        case .other: return "Pick the profile that should open this link."
        }
    }

    var label: String {
        switch self {
        case .magicLink: return "Email sign-in link"
        case .sso: return "SSO sign-in"
        case .signIn: return "Sign-in link"
        case .other: return "Claude link"
        }
    }

    var symbol: String {
        switch self {
        case .magicLink: return "envelope.badge.fill"
        case .sso: return "key.fill"
        case .signIn: return "person.badge.key.fill"
        case .other: return "link"
        }
    }
}

extension URL {
    /// The link without its query or fragment, which is where sign-in tokens
    /// live, so it's safe to show on screen.
    var safeDisplay: String {
        "claude://" + (host ?? "") + path
    }
}
