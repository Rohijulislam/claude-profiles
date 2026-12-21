import AppKit
import Foundation

/// Profiles that open by themselves when you log in (with "Open at login" on
/// for this app). Stored by profile id, the default install included.
enum Startup {
    static let key = "startupProfiles"

    static var ids: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func set(_ id: String, _ on: Bool) {
        var all = ids
        if on { all.insert(id) } else { all.remove(id) }
        UserDefaults.standard.set(all.sorted(), forKey: key)
    }

    /// True when macOS started this app as a login item. Checked while the
    /// launch's open-application event is still current.
    static func launchedAtLogin() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }
}
