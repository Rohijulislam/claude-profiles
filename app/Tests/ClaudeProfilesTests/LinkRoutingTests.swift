import Foundation
import SQLite3
import XCTest
@testable import ClaudeProfiles

final class LinkKindTests: XCTestCase {
    func testClassifiesSignInLinks() {
        XCTAssertEqual(LinkKind(URL(string: "claude://claude.ai/magic-link#abc:def")!), .magicLink)
        XCTAssertEqual(LinkKind(URL(string: "claude://claude.ai/sso-callback?code=1")!), .sso)
        XCTAssertEqual(LinkKind(URL(string: "claude://claude.ai/login")!), .signIn)
        XCTAssertEqual(LinkKind(URL(string: "claude://claude.ai/new")!), .other)
        XCTAssertEqual(LinkKind(URL(string: "claude://code/new?window=new")!), .other)
        XCTAssertTrue(LinkKind.magicLink.isSignIn)
        XCTAssertFalse(LinkKind.other.isSignIn)
    }

    func testDisplayNeverShowsTokens() {
        let url = URL(string: "claude://claude.ai/magic-link?x=secret#token:secret")!
        XCTAssertEqual(url.safeDisplay, "claude://claude.ai/magic-link")
        XCTAssertFalse(url.safeDisplay.contains("secret"))
    }
}

final class SuggestionTests: XCTestCase {
    private func profile(_ slug: String, usedHoursAgo: Double?) -> Profile {
        Profile(slug: slug, displayName: slug, color: .blue, note: "", typeID: nil, createdAt: nil,
                lastUsed: usedHoursAgo.map { Date().addingTimeInterval(-$0 * 3600) },
                dataDir: URL(fileURLWithPath: "/tmp/Claude-\(slug)"), isDefault: false)
    }

    private lazy var work = profile("Work", usedHoursAgo: 5)
    private lazy var personal = profile("Personal", usedHoursAgo: 1)
    private lazy var client = profile("Client", usedHoursAgo: 0.1)
    private var all: [Profile] { [work, personal, client] }

    func testSignInPrefersRunningSignedOutProfile() {
        let id = LinkRouter.suggest(for: .magicLink, profiles: all, running: ["Work", "Client"],
                                    signedOut: ["Work"], lastLaunched: "Client")
        XCTAssertEqual(id, "Work")
    }

    func testSignInPrefersLastLaunchedAmongWaiting() {
        let id = LinkRouter.suggest(for: .sso, profiles: all, running: ["Work", "Personal"],
                                    signedOut: ["Work", "Personal"], lastLaunched: "Work")
        XCTAssertEqual(id, "Work")
    }

    func testSignInFallsBackToMostRecentWaiting() {
        let id = LinkRouter.suggest(for: .magicLink, profiles: all, running: ["Work", "Personal"],
                                    signedOut: ["Work", "Personal"], lastLaunched: nil)
        XCTAssertEqual(id, "Personal")
    }

    func testSignInWithNothingRunningPicksSignedOutProfile() {
        let id = LinkRouter.suggest(for: .magicLink, profiles: all, running: [],
                                    signedOut: ["Work"], lastLaunched: "Client")
        XCTAssertEqual(id, "Work")
    }

    func testSignInWhenAllSignedInUsesLastLaunched() {
        let id = LinkRouter.suggest(for: .magicLink, profiles: all, running: ["Work"],
                                    signedOut: [], lastLaunched: "Personal")
        XCTAssertEqual(id, "Personal")
    }

    func testOtherLinksGoToRunningProfile() {
        let id = LinkRouter.suggest(for: .other, profiles: all, running: ["Work"],
                                    signedOut: ["Work"], lastLaunched: "Client")
        XCTAssertEqual(id, "Work")
        let last = LinkRouter.suggest(for: .other, profiles: all, running: ["Work", "Client"],
                                      signedOut: [], lastLaunched: "Client")
        XCTAssertEqual(last, "Client")
    }

    @MainActor
    func testPickerListsSuggestionFirstAndLabelsIt() {
        let model = LinkPickerModel()
        model.load(url: URL(string: "claude://claude.ai/magic-link#a:b")!, profiles: all,
                   running: ["Work", "Client"], signIn: ["Work": .signedOut, "Client": .signedIn],
                   lastLaunched: "Client")
        XCTAssertEqual(model.rows.map(\.id), ["Work", "Client", "Personal"])
        XCTAssertEqual(model.selected?.id, "Work")
        XCTAssertEqual(model.suggestionLabel(model.rows[0]), "Waiting for sign-in")
        XCTAssertNil(model.suggestionLabel(model.rows[1]))
        model.move(-1)
        XCTAssertEqual(model.selected?.id, "Personal")
    }
}

final class SignInTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("cp-signin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A cookie table shaped like Chromium's, with the columns the check reads.
    private func makeCookies(_ rows: [(host: String, name: String, expires: Int64)]) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("Cookies").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        sqlite3_exec(db, "CREATE TABLE cookies (host_key TEXT, name TEXT, expires_utc INTEGER)", nil, nil, nil)
        for r in rows {
            sqlite3_exec(db, "INSERT INTO cookies VALUES ('\(r.host)', '\(r.name)', \(r.expires))", nil, nil, nil)
        }
    }

    private func chromiumTime(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
    }

    func testNoCookieStoreIsUnknown() {
        XCTAssertEqual(SignIn.state(of: dir), .unknown)
    }

    func testLiveSessionKeyIsSignedIn() {
        makeCookies([(".claude.ai", "sessionKey", chromiumTime(Date().addingTimeInterval(86_400)))])
        XCTAssertEqual(SignIn.state(of: dir), .signedIn)
    }

    func testExpiredOrMissingSessionKeyIsSignedOut() {
        makeCookies([(".claude.ai", "sessionKey", chromiumTime(Date().addingTimeInterval(-60))),
                     (".claude.ai", "lastActiveOrg", chromiumTime(Date().addingTimeInterval(86_400))),
                     (".example.com", "sessionKey", chromiumTime(Date().addingTimeInterval(86_400)))])
        XCTAssertEqual(SignIn.state(of: dir), .signedOut)
    }
}
