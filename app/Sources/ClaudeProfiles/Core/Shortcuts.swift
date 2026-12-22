import AppKit
import Carbon
import Foundation

/// A key plus modifiers, as Carbon's RegisterEventHotKey takes them.
struct KeyCombo: Hashable, Codable {
    let keyCode: UInt32
    /// Carbon modifier mask (cmdKey, optionKey, controlKey, shiftKey).
    let modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        self.init(keyCode: UInt32(event.keyCode), modifiers: m)
    }

    /// "4096:45" for storage.
    var storage: String { "\(modifiers):\(keyCode)" }

    init?(storage: String) {
        let parts = storage.split(separator: ":")
        guard parts.count == 2, let m = UInt32(parts[0]), let k = UInt32(parts[1]) else { return nil }
        self.init(keyCode: k, modifiers: m)
    }

    /// A global shortcut needs ⌘, ⌃ or ⌥ (⇧ alone would eat typing), except
    /// function keys, which can stand alone.
    var isUsableGlobally: Bool {
        let strong = UInt32(cmdKey | optionKey | controlKey)
        return modifiers & strong != 0 || KeyNames.isFunctionKey(keyCode)
    }

    /// "⌃⌥⇧⌘K", in the order macOS menus use.
    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }
}

enum KeyNames {
    private static let special: [UInt32: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]

    /// US layout fallback when the current layout has no key map (some
    /// input methods).
    private static let ansi: [UInt32: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
        37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
        9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z", 29: "0", 18: "1", 19: "2", 20: "3", 21: "4",
        23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 50: "`", 27: "-", 24: "=", 33: "[", 30: "]",
        42: "\\", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/",
    ]

    static func isFunctionKey(_ code: UInt32) -> Bool {
        special[code].map { $0.hasPrefix("F") && $0.count <= 3 } ?? false
    }

    static func name(for code: UInt32) -> String {
        if let s = special[code] { return s }
        return character(for: UInt16(code)) ?? ansi[code] ?? "#\(code)"
    }

    /// What the key types on the current keyboard layout, so a German or
    /// French user sees their own letters.
    private static func character(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { buffer -> OSStatus in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .controlCharacters)
        return s.isEmpty ? nil : s.uppercased()
    }
}

/// Things a global shortcut can do.
enum ShortcutAction: Hashable, Identifiable {
    case quickSwitch, ask, prompts, inbox, nextProfile, newChat, newCodeSession, continueSession, showMenu, showActivity
    case profile(String)

    var id: String { key }

    static let globals: [ShortcutAction] = [.quickSwitch, .ask, .prompts, .inbox, .nextProfile, .newChat, .newCodeSession,
                                            .continueSession, .showMenu, .showActivity]

    var key: String {
        switch self {
        case .quickSwitch: return "quickSwitch"
        case .ask: return "ask"
        case .prompts: return "prompts"
        case .inbox: return "inbox"
        case .nextProfile: return "nextProfile"
        case .newChat: return "newChat"
        case .newCodeSession: return "newCodeSession"
        case .continueSession: return "continueSession"
        case .showMenu: return "showMenu"
        case .showActivity: return "showActivity"
        case .profile(let id): return "profile:\(id)"
        }
    }

    var title: String {
        switch self {
        case .quickSwitch: return "Quick Switch"
        case .ask: return "Ask Claude"
        case .prompts: return "Saved prompts"
        case .inbox: return "Open Inbox"
        case .nextProfile: return "Next running profile"
        case .newChat: return "New chat"
        case .newCodeSession: return "New Code session"
        case .continueSession: return "Continue latest session"
        case .showMenu: return "Show menu bar panel"
        case .showActivity: return "Open Activity"
        case .profile: return "Open profile"
        }
    }

    var detail: String {
        switch self {
        case .quickSwitch: return "Search and switch to any profile"
        case .ask: return "Type a prompt, pick the account: chat, Code or Cowork"
        case .prompts: return "Find a prompt you saved, fill it in and send or copy it"
        case .inbox: return "Every Claude Code session, and what needs you"
        case .nextProfile: return "Cycle through the profiles that are open"
        case .newChat: return "In the profile you're using (or the last one)"
        case .newCodeSession: return "In the profile you're using (or the last one)"
        case .continueSession: return "Reopen your most recent Claude Code session where it ran"
        case .showMenu: return "Profiles, sessions and status from the keyboard"
        case .showActivity: return "Time, prompts and projects"
        case .profile: return "Launch or bring it to the front"
        }
    }

    var defaultCombo: KeyCombo? {
        let ctrlOpt = UInt32(controlKey | optionKey)
        switch self {
        case .quickSwitch: return KeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey))
        case .ask: return KeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: ctrlOpt)
        case .prompts: return KeyCombo(keyCode: UInt32(kVK_ANSI_P), modifiers: ctrlOpt)
        case .inbox: return KeyCombo(keyCode: UInt32(kVK_ANSI_I), modifiers: ctrlOpt)
        case .nextProfile: return KeyCombo(keyCode: UInt32(kVK_ANSI_Grave), modifiers: ctrlOpt)
        case .newChat: return KeyCombo(keyCode: UInt32(kVK_ANSI_N), modifiers: ctrlOpt)
        case .newCodeSession: return KeyCombo(keyCode: UInt32(kVK_ANSI_N), modifiers: ctrlOpt | UInt32(shiftKey))
        case .continueSession: return KeyCombo(keyCode: UInt32(kVK_ANSI_J), modifiers: ctrlOpt)
        case .showMenu: return KeyCombo(keyCode: UInt32(kVK_ANSI_M), modifiers: ctrlOpt)
        case .showActivity, .profile: return nil
        }
    }
}

/// Which keys do what, stored in user defaults. An action with no entry uses
/// its default; an empty entry means "off".
struct Shortcuts {
    static let key = "globalShortcuts"
    static let positionalKey = "globalProfileShortcuts"
    private static let legacySwitcherKey = "globalQuickSwitchShortcut"

    var defaults: UserDefaults = .standard

    private var stored: [String: String] { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    /// Profiles without their own shortcut get ⌃⌥1–9 by position.
    var positional: Bool {
        get { defaults.object(forKey: Self.positionalKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.positionalKey) }
    }

    /// The shortcut set by hand (or the default), nil when off or unset.
    func combo(for action: ShortcutAction) -> KeyCombo? {
        if let s = stored[action.key] { return s.isEmpty ? nil : KeyCombo(storage: s) }
        if action == .quickSwitch, defaults.object(forKey: Self.legacySwitcherKey) as? Bool == false { return nil }
        return action.defaultCombo
    }

    func isCustomized(_ action: ShortcutAction) -> Bool { stored[action.key] != nil }

    /// Assigns `combo` (nil turns the action off). A combo can do one thing:
    /// whatever had it loses it. Returns that action.
    @discardableResult
    func set(_ combo: KeyCombo?, for action: ShortcutAction, profiles: [Profile] = []) -> ShortcutAction? {
        var all = stored
        var taken: ShortcutAction?
        if let combo {
            for other in ShortcutAction.globals + profiles.map({ .profile($0.id) }) where other != action {
                if self.combo(for: other) == combo {
                    all[other.key] = ""
                    taken = other
                }
            }
        }
        all[action.key] = combo?.storage ?? ""
        defaults.set(all, forKey: Self.key)
        return taken
    }

    /// Back to the default (for a profile: back to its position number).
    func reset(_ action: ShortcutAction) {
        var all = stored
        all[action.key] = nil
        defaults.set(all, forKey: Self.key)
    }

    func resetAll() {
        defaults.removeObject(forKey: Self.key)
        defaults.removeObject(forKey: Self.positionalKey)
        defaults.removeObject(forKey: Self.legacySwitcherKey)
    }

    /// What's registered: hand-set and default shortcuts first, then ⌃⌥n by
    /// position for profiles without their own, skipping combos in use.
    func bindings(profiles: [Profile]) -> [(action: ShortcutAction, combo: KeyCombo)] {
        var out: [(action: ShortcutAction, combo: KeyCombo)] = []
        var used: Set<KeyCombo> = []
        func add(_ a: ShortcutAction, _ c: KeyCombo?) {
            guard let c, !used.contains(c) else { return }
            used.insert(c)
            out.append((a, c))
        }
        // A default never takes a combo you gave something else by hand.
        let byHand = Set((ShortcutAction.globals + profiles.map { .profile($0.id) })
            .filter(isCustomized).compactMap(combo(for:)))
        for a in ShortcutAction.globals {
            let c = combo(for: a)
            if !isCustomized(a), let c, byHand.contains(c) { continue }
            add(a, c)
        }
        for p in profiles { add(.profile(p.id), combo(for: .profile(p.id))) }
        if positional {
            for (i, p) in profiles.prefix(9).enumerated() where !isCustomized(.profile(p.id)) {
                add(.profile(p.id), positionalCombo(i))
            }
        }
        return out
    }

    func positionalCombo(_ index: Int) -> KeyCombo? {
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        guard digits.indices.contains(index) else { return nil }
        return KeyCombo(keyCode: UInt32(digits[index]), modifiers: UInt32(controlKey | optionKey))
    }

    /// The shortcut a profile actually has, and whether it comes from its position.
    func effective(for profile: Profile, profiles: [Profile]) -> (combo: KeyCombo, positional: Bool)? {
        guard let b = bindings(profiles: profiles).first(where: { $0.action == .profile(profile.id) }) else { return nil }
        return (b.combo, !isCustomized(.profile(profile.id)))
    }
}
