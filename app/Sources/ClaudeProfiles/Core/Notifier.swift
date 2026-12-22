import AppKit
import UserNotifications

/// macOS notifications for the Agent Inbox. Clicking one opens that session
/// in the profile it belongs to.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// (profile id, session id) of a clicked notification.
    var onOpen: ((String, String) -> Void)?
    /// Run id of a clicked scheduled-prompt notification.
    var onOpenRun: ((String) -> Void)?

    /// A notification about a project's Git identity was clicked.
    var onOpenIdentity: (() -> Void)?

    private static let category = "agent-session"
    private static let openAction = "open"

    /// UNUserNotificationCenter only exists for a real app bundle; the CLI and
    /// tests run the same binary without one.
    static var available: Bool { Paths.isRunningFromBundle && Bundle.main.bundleIdentifier != nil }

    func setUp() {
        guard Self.available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: Self.openAction, title: "Open", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [open], intentIdentifiers: [], options: []),
        ])
    }

    /// Asks macOS once; afterwards the answer lives in System Settings.
    func requestPermission(_ done: @escaping (Bool) -> Void) {
        guard Self.available else { done(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { done(granted) }
        }
    }

    func status(_ done: @escaping (UNAuthorizationStatus) -> Void) {
        guard Self.available else { done(.denied); return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async { done(s.authorizationStatus) }
        }
    }

    func post(id: String, title: String, subtitle: String?, body: String?, profileID: String, sessionID: String,
              extra: [String: String] = [:]) {
        guard Self.available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle { content.subtitle = subtitle }
        if let body { content.body = body }
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.threadIdentifier = profileID
        content.userInfo = ["profile": profileID, "session": sessionID].merging(extra) { a, _ in a }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Removes a session's notifications once it's been dealt with.
    func clear(sessionIDs: [String]) {
        guard Self.available, !sessionIDs.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let ids = delivered.filter { sessionIDs.contains($0.request.content.userInfo["session"] as? String ?? "") }
                .map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier != UNNotificationDismissActionIdentifier, let run = info["run"] as? String {
            DispatchQueue.main.async { self.onOpenRun?(run) }
        } else if response.actionIdentifier != UNNotificationDismissActionIdentifier, info["identity"] != nil {
            DispatchQueue.main.async { self.onOpenIdentity?() }
        } else if response.actionIdentifier != UNNotificationDismissActionIdentifier,
           let profile = info["profile"] as? String, let session = info["session"] as? String {
            DispatchQueue.main.async { self.onOpen?(profile, session) }
        }
        done()
    }
}
