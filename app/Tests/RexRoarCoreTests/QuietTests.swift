import XCTest
@testable import RexRoarCore

final class QuietTests: XCTestCase {
    let sub = "\u{200B}↳ ideas"

    func testDecodesTheTabLabel() {
        let line = #"{"rows":[{"session_id":"s","block_id":"b","state":"done","tab":"​↳ ideas"}]}"#
        XCTAssertEqual(decodeRows(line)?.first?.tab, sub)
    }

    func testMatchesTheTabOrPaneLabelPastZeroWidthAndSpaces() {
        XCTAssertTrue(quiet(row("b1", "done", tab: sub), patterns: ["↳"]))
        XCTAssertTrue(quiet(row("b1", "done", label: "  \u{200B}\u{FEFF}↳ helper"), patterns: ["↳"]))
        XCTAssertTrue(quiet(row("b1", "done", tab: "\u{200B} bot: x"), patterns: ["nope", " bot:"]))
        XCTAssertFalse(quiet(row("b1", "done", tab: "main ↳ x"), patterns: ["↳"]), "only at the start")
        XCTAssertFalse(quiet(row("b1", "done", tab: sub), patterns: []), "no patterns is off")
        XCTAssertFalse(quiet(row("b1", "done", tab: sub), patterns: ["", "  "]), "blank patterns match nothing")
        XCTAssertFalse(quiet(row("b1", "done"), patterns: ["↳"]))
    }

    func testAQuietPaneMakesNoSoundOrBanner() {
        let fresh = [row("b1", "done", tab: sub), row("b2", "blocked", tab: sub), row("b3", "done")]
        let alert = alerting(fresh, quietHosts: [], looking: [], lengths: [:], minimum: 0, quietPanes: ["↳"])
        XCTAssertEqual(alert.map(\.block_id), ["b3"])
    }

    func testAQuietFinishOrFailureDoesNotCount() {
        let rows = [row("b1", "done", tab: sub), row("b2", "error", tab: sub), row("b3", "working")]
        XCTAssertEqual(summarize(rows, quiet: ["↳"]), Summary(mood: .working, count: 0))
        XCTAssertEqual(summarize(rows), Summary(mood: .blocked, count: 2), "without patterns they count")
    }

    func testAQuietBlockedPaneStillCounts() {
        let rows = [row("b1", "blocked", tab: sub), row("b2", "done")]
        XCTAssertEqual(summarize(rows, quiet: ["↳"]), Summary(mood: .blocked, count: 2))
    }

    func testJumpToNextSkipsAQuietFinish() {
        let rows = [row("b1", "blocked", tab: sub), row("b2", "done", tab: sub), row("b3", "done")]
        XCTAssertEqual(nextWaiting(rows, after: "b1", quiet: ["↳"])?.block_id, "b3")
    }

    private func row(_ id: String, _ state: String, label: String? = nil, tab: String? = nil) -> Row {
        var r = Row(session_id: "s", session: "s", block_id: id, window_id: nil, label: label, state: state,
                    kind: nil, app: nil, msg: nil, updated_at: nil)
        r.tab = tab
        return r
    }
}
