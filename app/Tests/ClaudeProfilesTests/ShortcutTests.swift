import Carbon
import XCTest
@testable import ClaudeProfiles

final class ShortcutTests: XCTestCase {
    private var defaults: UserDefaults!
    private var shortcuts: Shortcuts!
    private let ctrlOpt = UInt32(controlKey | optionKey)

    override func setUp() {
        defaults = UserDefaults(suiteName: "shortcut-tests-\(UUID().uuidString)")!
        shortcuts = Shortcuts(defaults: defaults)
    }

    private func profile(_ slug: String) -> Profile {
        Profile(slug: slug, displayName: slug, color: .blue, note: "", typeID: nil, createdAt: nil, lastUsed: nil,
                dataDir: URL(fileURLWithPath: "/tmp/Claude-\(slug)"), isDefault: false)
    }

    func testDisplayAndStorageRoundTrip() {
        let combo = KeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey))
        XCTAssertEqual(combo.display, "⌥⌘K")
        XCTAssertEqual(KeyCombo(storage: combo.storage), combo)
        XCTAssertEqual(KeyCombo(keyCode: UInt32(kVK_ANSI_N), modifiers: ctrlOpt | UInt32(shiftKey)).display, "⌃⌥⇧N")
        XCTAssertEqual(KeyCombo(keyCode: UInt32(kVK_F5), modifiers: 0).display, "F5")
        XCTAssertNil(KeyCombo(storage: "nonsense"))
    }

    func testOnlyStrongModifiersOrFunctionKeysAreGlobal() {
        XCTAssertTrue(KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: ctrlOpt).isUsableGlobally)
        XCTAssertTrue(KeyCombo(keyCode: UInt32(kVK_F6), modifiers: 0).isUsableGlobally)
        XCTAssertFalse(KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: 0).isUsableGlobally)
        XCTAssertFalse(KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(shiftKey)).isUsableGlobally)
    }

    func testDefaultsAndPositionalNumbers() {
        let list = [profile("A"), profile("B")]
        let b = shortcuts.bindings(profiles: list)
        XCTAssertEqual(b.first { $0.action == .quickSwitch }?.combo.display, "⌥⌘K")
        XCTAssertEqual(b.first { $0.action == .newChat }?.combo.display, "⌃⌥N")
        XCTAssertNil(b.first { $0.action == .showActivity }, "no default")
        XCTAssertEqual(shortcuts.effective(for: list[1], profiles: list)?.combo.display, "⌃⌥2")
        XCTAssertEqual(shortcuts.effective(for: list[1], profiles: list)?.positional, true)
        shortcuts.positional = false
        XCTAssertNil(shortcuts.effective(for: list[1], profiles: list))
    }

    func testOwnShortcutBeatsPositionAndFreesTheNumber() {
        let list = [profile("A"), profile("B"), profile("C")]
        let w = KeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: ctrlOpt)
        shortcuts.set(w, for: .profile("B"), profiles: list)
        XCTAssertEqual(shortcuts.effective(for: list[1], profiles: list)?.combo, w)
        XCTAssertEqual(shortcuts.effective(for: list[1], profiles: list)?.positional, false)
        XCTAssertEqual(shortcuts.effective(for: list[2], profiles: list)?.combo.display, "⌃⌥3", "C keeps its own number")
        // Taking ⌃⌥3 by hand for A: C's positional ⌃⌥3 is skipped, not doubled.
        shortcuts.set(shortcuts.positionalCombo(2), for: .profile("A"), profiles: list)
        let combos = shortcuts.bindings(profiles: list).map(\.combo)
        XCTAssertEqual(combos.count, Set(combos).count, "never two actions on one combo")
        XCTAssertNil(shortcuts.effective(for: list[2], profiles: list))
    }

    func testTakingAComboTurnsTheOtherActionOff() {
        let taken = shortcuts.set(KeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey)), for: .showActivity)
        XCTAssertEqual(taken, .quickSwitch)
        XCTAssertNil(shortcuts.combo(for: .quickSwitch))
        XCTAssertTrue(shortcuts.isCustomized(.quickSwitch))
        shortcuts.reset(.quickSwitch)
        XCTAssertEqual(shortcuts.combo(for: .quickSwitch)?.display, "⌥⌘K")
        shortcuts.set(nil, for: .newChat)
        XCTAssertNil(shortcuts.combo(for: .newChat), "cleared means off")
        shortcuts.resetAll()
        XCTAssertEqual(shortcuts.combo(for: .newChat)?.display, "⌃⌥N")
    }

    func testOldQuickSwitchToggleStillRespected() {
        defaults.set(false, forKey: "globalQuickSwitchShortcut")
        XCTAssertNil(shortcuts.combo(for: .quickSwitch))
    }

    func testArrowKeysMoveThroughGrid() {
        let nav = GridNav()
        nav.width = 236 * 3 - 16   // three columns
        nav.update(ids: ["a", "b", "c", "d", "e"], list: false)
        XCTAssertEqual(nav.columns, 3)
        XCTAssertEqual(nav.step(from: nil, by: 1), "a")
        XCTAssertEqual(nav.step(from: nil, by: -1), "e")
        XCTAssertEqual(nav.step(from: "a", by: nav.columns), "d")
        XCTAssertEqual(nav.step(from: "d", by: nav.columns), "d", "stays put at the edge")
        XCTAssertEqual(nav.step(from: "b", by: -1), "a")
        nav.update(ids: ["a", "b"], list: true)
        XCTAssertEqual(nav.columns, 1)
    }
}
