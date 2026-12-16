import XCTest
@testable import RexRoarCore

final class AlertsTests: XCTestCase {
    func testNobodyIsWatchingAnIdleOrLockedMac() {
        XCTAssertTrue(present(idle: 5, locked: false))
        XCTAssertFalse(present(idle: 120, locked: false), "walked away")
        XCTAssertFalse(present(idle: 1, locked: true))
    }
}
