import Carbon
import Foundation

/// System-wide shortcuts (see Shortcuts for which keys do what). Carbon's
/// RegisterEventHotKey needs no Accessibility permission. A combo another
/// app already holds fails to register; those are reported in `failed`.
final class GlobalHotKey {
    static let shared = GlobalHotKey()

    var perform: ((ShortcutAction) -> Void)?
    /// Action keys whose shortcut couldn't be registered (taken by another app).
    private(set) var failed: Set<String> = []

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: ShortcutAction] = [:]
    private var handler: EventHandlerRef?
    private var current: [(action: ShortcutAction, combo: KeyCombo)] = []
    private var suspended = false

    private static let signature = OSType(0x4350_5246) // "CPRF"

    func apply(_ bindings: [(action: ShortcutAction, combo: KeyCombo)]) {
        current = bindings
        guard !suspended else { return }
        installHandler()
        unregisterAll()
        var failed: Set<String> = []
        for (i, b) in bindings.enumerated() {
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(b.combo.keyCode, b.combo.modifiers,
                                             EventHotKeyID(signature: Self.signature, id: id),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[id] = b.action
            } else {
                failed.insert(b.action.key)
            }
        }
        self.failed = failed
    }

    /// While a shortcut is being recorded, so pressing one that's in use
    /// records it instead of running it.
    func suspend() {
        suspended = true
        unregisterAll()
    }

    func resume() {
        suspended = false
        apply(current)
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            DispatchQueue.main.async {
                if let action = GlobalHotKey.shared.actions[n] { GlobalHotKey.shared.perform?(action) }
            }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
