import Carbon
import XCTest
@testable import ClaudeProfiles

final class SavedPromptTests: XCTestCase {
    private var scratch: URL!
    private var savedRoot: URL!

    override func setUp() {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("prompts-\(UUID().uuidString)")
        savedRoot = PromptLibrary.root
        PromptLibrary.root = scratch
    }

    override func tearDown() {
        PromptLibrary.root = savedRoot
        try? FileManager.default.removeItem(at: scratch)
    }

    private func prompt(_ title: String, _ text: String = "text", tags: [String] = [], pinned: Bool = false,
                        used: Double? = nil, created: Double = 0) -> SavedPrompt {
        SavedPrompt(title: title, text: text, tags: tags, pinned: pinned, createdAt: Date(timeIntervalSince1970: created),
                    updatedAt: Date(timeIntervalSince1970: created), lastUsed: used.map(Date.init(timeIntervalSince1970:)))
    }

    // MARK: Storage

    func testSaveAndLoadRoundTrip() throws {
        XCTAssertEqual(PromptLibrary.load(), [], "no file yet")
        var p = prompt("Reply", "Hi {{name}}\n\"ok\" 👋", tags: ["Email"], pinned: true, used: 50)
        p.mode = "code"
        p.useCount = 3
        try PromptLibrary.save([p])
        XCTAssertEqual(PromptLibrary.load(), [p])
    }

    func testOnlyTheTextIsRequired() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try Data(#"[{"text": "Summarize this page", "somethingNew": 1}]"#.utf8).write(to: PromptLibrary.file)
        let p = try XCTUnwrap(PromptLibrary.load().first)
        XCTAssertEqual(p.title, "Summarize this page")
        XCTAssertFalse(p.pinned)
    }

    func testAnUnreadableFileIsSetAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try Data("[{ my prompts, broken".utf8).write(to: PromptLibrary.file)
        XCTAssertEqual(PromptLibrary.load(), [])
        try PromptLibrary.save([prompt("New")])
        let aside = try FileManager.default.contentsOfDirectory(atPath: scratch.path).filter { $0.hasPrefix("prompts-unreadable-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try String(contentsOf: scratch.appendingPathComponent(aside[0]), encoding: .utf8), "[{ my prompts, broken")
    }

    // MARK: Titles, tags, search

    func testTitleFromText() {
        XCTAssertEqual(PromptLibrary.title(for: "\n  Fix the bug.\nThen test"), "Fix the bug")
        XCTAssertEqual(PromptLibrary.title(for: "one two three four five six seven"), "one two three four five six…")
        XCTAssertEqual(PromptLibrary.title(for: " \n "), "Untitled")
    }

    func testTagsAreCleanedAndReuseKnownSpelling() {
        XCTAssertEqual(PromptLibrary.tags(from: "work, #Email, email,, Client A ", known: ["Work"]), ["Work", "Email", "Client A"])
    }

    func testPinnedThenRecentlyUsedAndNewOnesCountAsRecent() {
        let list = [prompt("Old", used: 10), prompt("Pinned", pinned: true, used: 1), prompt("Just added", created: 99), prompt("Used", used: 50)]
        XCTAssertEqual(PromptLibrary.sorted(list).map(\.title), ["Pinned", "Just added", "Used", "Old"])
        XCTAssertEqual(PromptLibrary.sorted(list, by: .name).map(\.title), ["Pinned", "Just added", "Old", "Used"])
    }

    func testSearchNeedsEveryWordAndRanksTitlesFirst() {
        let list = [prompt("Weekly notes", "please review them", used: 90), prompt("Code review", tags: ["Dev"]),
                    prompt("Résumé feedback", tags: ["Review"])]
        XCTAssertEqual(PromptLibrary.search(list, "review").map(\.title), ["Code review", "Résumé feedback", "Weekly notes"])
        XCTAssertEqual(PromptLibrary.search(list, "review dev").map(\.title), ["Code review"])
        XCTAssertEqual(PromptLibrary.search(list, "resume").map(\.title), ["Résumé feedback"])
        XCTAssertEqual(PromptLibrary.search(list, "compact"), [])
        XCTAssertEqual(PromptLibrary.search(list, " ").count, 3)
    }

    // MARK: Blanks

    func testBlanksOnceInOrder() {
        XCTAssertEqual(PromptTemplate.blanks(in: "{{Tone}} on {{ topic name }}, {{tone}}, {{clipboard}}"), ["Tone", "topic name", "clipboard"])
        XCTAssertEqual(PromptTemplate.blanks(in: "{{}} {{ a.b }} {{ x | y }} ${{ secrets.KEY }} {one}"), [], "code isn't a blank")
    }

    func testFillKeepsUnansweredBlanksAndNeverFillsAValue() {
        let text = "{{A}} {{ a }} {{b}} {{c}}"
        XCTAssertEqual(PromptTemplate.fill(text, ["a": "{{b}}", "c": "$1 \\0"]), "{{b}} {{b}} {{b}} $1 \\0")
        XCTAssertEqual(PromptTemplate.fill(text, ["b": "x"]), "{{A}} {{ a }} x {{c}}")
    }

    // MARK: In the Ask bar

    @MainActor
    func testFillingGoesThroughEachBlankAndBack() {
        let m = AskModel()
        m.prompt = "my own text"
        m.use(SavedPrompt(title: "T", text: "About {{topic}} for {{who}}", mode: "code"))
        XCTAssertEqual(m.stage, .fill)
        XCTAssertEqual(m.mode, .code)
        m.answer = " cats "
        m.nextBlank()
        XCTAssertEqual(m.blank, "who")
        m.nextBlank(-1)
        XCTAssertEqual(m.answer, "cats", "going back shows the answer")
        m.nextBlank()
        m.answer = "kids"
        m.nextBlank()
        XCTAssertEqual(m.stage, .compose)
        XCTAssertEqual(m.prompt, "About cats for kids\n\nmy own text")
    }

    @MainActor
    func testLeavingTheListKeepsATypedSlashCommand() {
        let m = AskModel()
        m.pick(from: .slash)
        m.search = "zzz-no-such-prompt"
        m.searchChanged()
        XCTAssertEqual(m.stage, .compose)
        XCTAssertEqual(m.prompt, "/zzz-no-such-prompt")

        m.prompt = "draft"
        m.pick(from: .key)
        m.search = "abc"
        m.leavePicker()
        XCTAssertEqual(m.prompt, "draft")
    }

    // MARK: Shortcut

    func testTheDefaultShortcutNeverTakesOneSetByHand() {
        let shortcuts = Shortcuts(defaults: UserDefaults(suiteName: "prompt-tests-\(UUID().uuidString)")!)
        let p = Profile(slug: "A", displayName: "A", color: .blue, note: "", typeID: nil, createdAt: nil, lastUsed: nil,
                        dataDir: URL(fileURLWithPath: "/tmp/Claude-A"), isDefault: false)
        let combo = KeyCombo(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | optionKey))
        XCTAssertEqual(shortcuts.bindings(profiles: [p]).first { $0.combo == combo }?.action, .prompts)
        shortcuts.set(combo, for: .prompts)
        shortcuts.reset(.prompts)
        // As a profile's own key from before this shortcut existed.
        shortcuts.defaults.set(["profile:A": combo.storage], forKey: Shortcuts.key)
        XCTAssertEqual(shortcuts.bindings(profiles: [p]).first { $0.combo == combo }?.action, .profile("A"))
    }
}
