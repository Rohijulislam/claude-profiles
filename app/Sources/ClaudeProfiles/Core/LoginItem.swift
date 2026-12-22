import Foundation
import ServiceManagement

/// "Open at login", through the system Login Items list.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Keys for settings that the window, the menu bar and the store all read.
enum SettingKey {
    static let showMenuBar = "showMenuBarIcon"
    static let watchdog = "rehomeAfterUpdates"
    static let dismissedSignInTip = "dismissedSignInTip"
    static let planLimits = "showPlanLimits"
    static let dismissedLimitsTip = "dismissedLimitsTip"
    static let agentAlerts = "agentAlerts"
    static let alertFinished = "agentAlertFinished"
    static let alertsInFront = "agentAlertsInFront"
    static let inboxDismissed = "inboxDismissed"
    static let identityAlerted = "identityAlerted"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}
