import XCTest
@testable import RexRoarCore

final class AlertsTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1000)

    func testATurnIsTimedFromWorkingToStopping() {
        var clock = TurnClock()
        XCTAssertEqual(clock.observe([row("b1", "working")], now: t0), [:])
        XCTAssertEqual(clock.observe([row("b1", "working")], now: t0 + 10), [:], "still the same turn")
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0 + 45), ["b1": 45])
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0 + 60), [:], "timed once")
    }

    func testATurnSeenOnlyAtItsEndHasNoLength() {
        var clock = TurnClock()
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0), [:])
    }

    func testALengthIsNeverReusedForALaterTurn() {
        var clock = TurnClock()
        _ = clock.observe([row("b1", "working")], now: t0)
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0 + 5), ["b1": 5])
        // The next turn's working state is never seen.
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0 + 600), [:], "unknown, not 5s")
    }

    func testATurnSurvivesItsFeedRestarting() {
        var clock = TurnClock()
        _ = clock.observe([row("b1", "working")], now: t0)
        _ = clock.observe([], now: t0 + 100)
        _ = clock.observe([row("b1", "working")], now: t0 + 120)
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0 + 600), ["b1": 600])
    }

    func testAClosedTerminalIsForgottenAfterADay() {
        var clock = TurnClock()
        _ = clock.observe([row("b1", "working")], now: t0)
        _ = clock.observe([], now: t0 + 86_401)
        XCTAssertEqual(clock.observe([row("b1", "done")], now: t0 + 86_500), [:])
    }

    func testNobodyIsWatchingAnIdleOrLockedMac() {
        XCTAssertTrue(present(idle: 5, locked: false, asleep: false))
        XCTAssertTrue(present(idle: 300, locked: false, asleep: false), "reading a long turn's output")
        XCTAssertFalse(present(idle: 900, locked: false, asleep: false), "walked away")
        XCTAssertFalse(present(idle: 1, locked: false, asleep: true), "display asleep")
        XCTAssertFalse(present(idle: 1, locked: true, asleep: false))
    }

    func testWhatToAlertAbout() {
        var remote = row("b2", "done")
        remote.host = "studio"
        let fresh = [row("b1", "blocked"), remote, row("b3", "done"), row("b4", "done")]
        let alert = alerting(
            fresh, quietHosts: ["studio"], looking: [row("b1", "blocked").key], lengths: ["b3": 5, "b4": 60], minimum: 30)
        XCTAssertEqual(alert.map(\.block_id), ["b4"], "watched, first list from a feed, and a quick finish stay quiet")
    }

    func testAQuickFinishIsNotWorthABanner() {
        let done = row("b1", "done")
        XCTAssertFalse(worthTelling(done, lasted: 5, minimum: 30))
        XCTAssertTrue(worthTelling(done, lasted: 30, minimum: 30))
        XCTAssertTrue(worthTelling(done, lasted: nil, minimum: 30), "unknown length: tell")
        XCTAssertTrue(worthTelling(row("b1", "blocked"), lasted: 1, minimum: 30), "blocked always")
        XCTAssertTrue(worthTelling(done, lasted: 5, minimum: 0), "minimum off")
    }

    func testEachEventHasItsOwnSound() {
        let sounds = Sounds(blocked: "Funk", error: "Basso", done: nil)
        XCTAssertEqual(sounds.pick([row("b1", "done"), row("b2", "error")], important: []), "Basso")
        XCTAssertEqual(sounds.pick([row("b1", "done"), row("b2", "blocked")], important: []), "Funk")
        XCTAssertNil(sounds.pick([row("b1", "done")], important: []), "done is silent")
        XCTAssertNil(sounds.pick([], important: []))
    }

    func testAnImportantSessionHasItsOwnSound() {
        var sounds = Sounds(blocked: "Funk", error: "Basso", done: nil)
        sounds.important = "Hero"
        var vip = row("b1", "done")
        vip.session = "prod"
        XCTAssertEqual(sounds.pick([row("b2", "blocked"), vip], important: ["prod"]), "Hero")
        sounds.important = nil
        XCTAssertEqual(sounds.pick([vip], important: ["prod"]), nil, "no important sound: the usual one")
    }

    func testALongWaitIsStale() {
        var r = row("b1", "blocked")
        r.updated_at = "1970-01-01T00:00:00Z"
        XCTAssertTrue(isStale(r, now: Date(timeIntervalSince1970: 1801), after: 1800))
        XCTAssertFalse(isStale(r, now: Date(timeIntervalSince1970: 1799), after: 1800))
        r.state = "working"
        XCTAssertFalse(isStale(r, now: Date(timeIntervalSince1970: 9999), after: 1800), "working is never stale")
        XCTAssertFalse(isStale(row("b2", "done"), now: t0, after: 1800), "no time")
    }

    func testRowsFromSeveralServersSortTogether() {
        var remote = row("b0", "blocked")
        remote.host = "studio"
        let merged = mergeRows(["": [row("b1", "working"), row("b2", "done")], "studio": [remote]])
        XCTAssertEqual(merged.map(\.block_id), ["b0", "b2", "b1"])
        XCTAssertEqual(merged[0].host, "studio")
    }

    private func row(_ id: String, _ state: String) -> Row {
        Row(session_id: "s", session: "s", block_id: id, window_id: nil, label: nil, state: state,
            kind: nil, app: nil, msg: nil, updated_at: nil)
    }
}
