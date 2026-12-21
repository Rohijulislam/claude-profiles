import XCTest
@testable import ClaudeProfiles

final class LimitsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private let sample = """
    {
      "five_hour": {"utilization": 63.0, "resets_at": "2026-12-13T09:40:00.123456+00:00"},
      "seven_day": {"utilization": 68, "resets_at": "2026-12-18T03:00:00+00:00"},
      "seven_day_oauth_apps": null,
      "seven_day_opus": {"utilization": 12.5, "resets_at": null},
      "seven_day_sonnet": {"utilization": 0.0, "resets_at": "2026-12-18T03:00:00Z"},
      "extra_usage": {"is_enabled": false, "monthly_limit": null, "used_credits": null, "utilization": null},
      "internal_codename": {"utilization": 4.7, "resets_at": "2026-12-13T09:40:00Z"},
      "some_flag": true
    }
    """

    func testParsesWindowsInOrder() throws {
        let l = try PlanLimits.parse(Data(sample.utf8), at: now)
        XCTAssertEqual(l.windows.map(\.key), ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"])
        XCTAssertEqual(l.session?.percent, 63)
        XCTAssertEqual(l.weekly?.percent, 68)
        XCTAssertEqual(l.fetchedAt, now)
        // Six fractional digits, none, and "Z" all parse.
        XCTAssertEqual(l.session?.resetsAt?.timeIntervalSince1970 ?? 0, 1_797_154_800.123, accuracy: 0.01)
        XCTAssertEqual(l.weekly?.resetsAt, ISO8601DateFormatter().date(from: "2026-12-18T03:00:00Z"))
        XCTAssertEqual(l.windows[3].resetsAt, l.weekly?.resetsAt)
        XCTAssertNil(l.windows[2].resetsAt)
        XCTAssertEqual(l.others.map(\.title), ["Weekly · Opus", "Weekly · Sonnet"])
        XCTAssertEqual(l.session?.title, "5-hour limit")
        XCTAssertEqual(l.weekly?.shortTitle, "7d")
    }

    func testExtraUsageOnlyWhenTurnedOn() throws {
        let json = #"{"five_hour": {"utilization": 1, "resets_at": null}, "extra_usage": {"is_enabled": true, "utilization": 25}}"#
        let l = try PlanLimits.parse(Data(json.utf8), at: now)
        XCTAssertEqual(l.windows.map(\.key), ["five_hour", "extra_usage"])
        XCTAssertEqual(l.others.first?.title, "Extra usage")
    }

    func testRejectsAnswersWithoutLimits() {
        XCTAssertThrowsError(try PlanLimits.parse(Data(#"{"error": "nope"}"#.utf8), at: now))
        XCTAssertThrowsError(try PlanLimits.parse(Data("[]".utf8), at: now))
    }

    func testWindowEmptiesAfterItsReset() {
        let w = LimitWindow(key: "five_hour", percent: 100, resetsAt: now.addingTimeInterval(60))
        XCTAssertTrue(w.isLimited)
        XCTAssertEqual(w.current(at: now), w)
        let after = w.current(at: now.addingTimeInterval(61))
        XCTAssertEqual(after.percent, 0)
        XCTAssertNil(after.resetsAt)
        XCTAssertFalse(after.isLimited)
    }

    func testBlockingAndPressure() {
        let soon = now.addingTimeInterval(3600), later = now.addingTimeInterval(86_400 * 3)
        var l = PlanLimits(windows: [LimitWindow(key: "five_hour", percent: 40, resetsAt: soon),
                                     LimitWindow(key: "seven_day", percent: 82, resetsAt: later)], fetchedAt: now)
        XCTAssertNil(l.blocking)
        XCTAssertEqual(l.pressure, 82)
        XCTAssertEqual(l.nextReset, soon)
        l.windows[0] = LimitWindow(key: "five_hour", percent: 100, resetsAt: soon)
        XCTAssertEqual(l.blocking?.key, "five_hour")
        l.windows[1] = LimitWindow(key: "seven_day", percent: 100, resetsAt: later)
        // Both used up: the weekly one is what really holds it back.
        XCTAssertEqual(l.blocking?.key, "seven_day")
        XCTAssertNil(l.current(at: later.addingTimeInterval(1)).blocking)
    }

    func testLevels() {
        XCTAssertEqual(LimitWindow(key: "x", percent: 74, resetsAt: nil).level, .normal)
        XCTAssertEqual(LimitWindow(key: "x", percent: 75, resetsAt: nil).level, .warning)
        XCTAssertEqual(LimitWindow(key: "x", percent: 90, resetsAt: nil).level, .critical)
        XCTAssertEqual(LimitWindow(key: "x", percent: 130, resetsAt: nil).clampedPercent, 100)
    }

    // MARK: Cookies

    private func hex(_ s: String) -> Data {
        var d = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            d.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return d
    }

    /// Vectors made with Python's PBKDF2 and openssl, not with this code.
    func testDerivesChromiumKey() {
        XCTAssertEqual(SafeStorage.derive(Data("testpass".utf8)), hex("73a918b22569bac1f404d58ca4d0ff1a"))
    }

    func testDecryptsCookieWithHostDigest() {
        let key = SafeStorage.derive(Data("testpass".utf8))
        let blob = Data("v10".utf8) + hex("3c4e8bc08485cd708b2963772d837cd60779b0358c5afbc615e8f3b07163976227a4e1317472d4be91bda5c574be773e61f87085f6f8d0fb0b94b4d047130d10")
        XCTAssertEqual(ClaudeCookies.decrypt(blob, host: ".claude.ai", key: key), "sk-ant-sid01-example")
    }

    func testDecryptsOlderCookieWithoutDigest() {
        let key = SafeStorage.derive(Data("testpass".utf8))
        let blob = Data("v10".utf8) + hex("e7c4c55ba69ba4cda07edca33642e65b")
        XCTAssertEqual(ClaudeCookies.decrypt(blob, host: ".claude.ai", key: key), "abc-org")
    }

    func testRejectsUnknownOrWrongCookies() {
        let key = SafeStorage.derive(Data("testpass".utf8))
        XCTAssertNil(ClaudeCookies.decrypt(Data("v11abc".utf8), host: ".claude.ai", key: key))
        let wrong = SafeStorage.derive(Data("other".utf8))
        let blob = Data("v10".utf8) + hex("e7c4c55ba69ba4cda07edca33642e65b")
        XCTAssertNotEqual(ClaudeCookies.decrypt(blob, host: ".claude.ai", key: wrong), "abc-org")
    }

    // MARK: Wording

    func testResetWording() {
        XCTAssertEqual(ResetTime.short(now.addingTimeInterval(30), now: now), "<1m")
        XCTAssertEqual(ResetTime.short(now.addingTimeInterval(38 * 60), now: now), "38m")
        XCTAssertEqual(ResetTime.short(now.addingTimeInterval(2 * 3600 + 14 * 60), now: now), "2h 14m")
        XCTAssertEqual(ResetTime.short(now.addingTimeInterval(-5), now: now), "now")
        XCTAssertEqual(ResetTime.back(now.addingTimeInterval(3600), now: now), "in 1h 0m")
        XCTAssertFalse(ResetTime.short(now.addingTimeInterval(3 * 86_400), now: now).contains("h "))
        XCTAssertTrue(ResetTime.long(now.addingTimeInterval(2 * 3600), now: now).hasPrefix("Resets in 2"))
        XCTAssertTrue(ResetTime.long(now.addingTimeInterval(3 * 86_400), now: now).hasPrefix("Resets "))
    }

    func testSavedCopyRoundTrips() throws {
        let l = try PlanLimits.parse(Data(sample.utf8), at: now)
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        let back = try d.decode([String: PlanLimits].self, from: e.encode(["work": l]))
        XCTAssertEqual(back["work"], l)
    }
}
