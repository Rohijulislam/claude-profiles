import XCTest
@testable import ClaudeProfiles

final class ColorTests: XCTestCase {
    func testPaletteHasTwentyUniqueColors() {
        let names = ProfileColor.palette.map(\.rawValue)
        XCTAssertEqual(names.count, 20)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testEveryPaletteColorRoundTripsThroughItsName() {
        for c in ProfileColor.palette {
            XCTAssertEqual(ProfileColor(rawValue: c.rawValue), c, c.rawValue)
            XCTAssertEqual(ProfileColor(rawValue: c.rawValue.uppercased()), c, "names are case-insensitive")
            XCTAssertFalse(c.isCustom)
        }
    }

    func testOldSavedColorsStillLoad() {
        for name in ["orange", "red", "yellow", "green", "teal", "blue", "purple", "pink"] {
            XCTAssertNotNil(ProfileColor(rawValue: name), name)
        }
        XCTAssertEqual(ProfileColor.named("no-such-color"), .orange)
    }

    func testTintsAreDistinct() {
        let tints = ProfileColor.palette.map { "\($0.hue)/\($0.adjustments.saturation)/\($0.adjustments.brightness)" }
        XCTAssertEqual(Set(tints).count, tints.count, "two palette colors would render the same icon")
    }

    func testGraphiteIsGrayAndOrangeIsUntouched() {
        let graphite = ProfileColor(rawValue: "graphite")!
        XCTAssertEqual(graphite.adjustments.saturation, 0)
        XCTAssertEqual(ProfileColor.orange.hue, 0)
        XCTAssertEqual(ProfileColor.orange.adjustments.saturation, 1)
        XCTAssertEqual(ProfileColor.orange.adjustments.brightness, 0)
    }

    func testCustomHexStillWorks() {
        let c = ProfileColor(rawValue: "#3366cc")
        XCTAssertEqual(c?.rawValue, "#3366CC")
        XCTAssertEqual(c?.isCustom, true)
    }
}
