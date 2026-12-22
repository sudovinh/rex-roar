import XCTest
@testable import RexRoarCore

final class IconArtTests: XCTestCase {
    func testIsASquareSixteenPixelGrid() {
        XCTAssertEqual(IconArt.height, 16)
        for (y, row) in IconArt.rows.enumerated() {
            XCTAssertEqual(row.count, 16, "row \(y)")
        }
    }

    func testEveryPixelHasAColour() {
        for row in IconArt.rows {
            for cell in row where cell != "." {
                XCTAssertNotNil(IconArt.palette[cell], "no colour for \(cell)")
            }
        }
    }

    func testColorLooksUpThePalette() {
        XCTAssertNil(IconArt.color(0, 0))
        XCTAssertEqual(IconArt.color(5, 1), 0x4ADE80)
        XCTAssertEqual(IconArt.color(6, 0), 0xFB923C)
        XCTAssertNil(IconArt.color(-1, 0))
        XCTAssertNil(IconArt.color(0, 99))
    }
}
