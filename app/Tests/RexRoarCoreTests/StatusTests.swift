import XCTest
@testable import RexRoarCore

final class StatusTests: XCTestCase {
    // A line captured from `rex do feed.lua --all` on a live server.
    let line = #"{"rows":[{"app":"probe","block_id":"block:1","kind":"question","label":"shell","session":"roar-probe","session_id":"session:1","state":"blocked","window_id":"window:1"},{"app":"claude-code","block_id":"block:2","label":"shell","session":"dotfiles","session_id":"session:2","state":"done","window_id":"window:2","msg":"Tests pass"}]}"#

    func testDecodesAFeedLine() {
        let rows = decodeRows(line)
        XCTAssertEqual(rows?.count, 2)
        XCTAssertEqual(rows?[0].state, "blocked")
        XCTAssertEqual(rows?[0].kind, "question")
        XCTAssertEqual(rows?[1].session, "dotfiles")
        XCTAssertEqual(rows?[1].msg, "Tests pass")
    }

    func testLuaEncodesAnEmptyListAsAnObject() {
        XCTAssertEqual(decodeRows(#"{"rows":{}}"#), [])
    }

    func testIgnoresLinesThatAreNotTheFeed() {
        XCTAssertNil(decodeRows("listening: 5 handlers, every session; Ctrl-C to stop"))
        XCTAssertNil(decodeRows(""))
    }

    func testBlockedWinsAndCountsEverythingWaiting() {
        let s = summarize(rows("working", "done", "blocked", "error"))
        XCTAssertEqual(s, Summary(mood: .blocked, count: 3))
    }

    func testDoneBeatsWorking() {
        XCTAssertEqual(summarize(rows("working", "done")), Summary(mood: .done, count: 1))
    }

    func testWorkingHasNoCount() {
        XCTAssertEqual(summarize(rows("working", "working")), Summary(mood: .working, count: 0))
    }

    func testLookingClearsFinishedAndFailedButNotBlocked() {
        let all = rows("working", "done", "blocked", "error")
        let left = unseen(all, seen: Set(all.map(\.key)))
        XCTAssertEqual(left.map(\.state), ["working", "blocked"])
    }

    func testANewReportFromASeenTerminalShowsAgain() {
        var row = rows("done")[0]
        let seen: Set = [row.key]
        row.updated_at = "later"
        XCTAssertEqual(unseen([row], seen: seen), [row])
    }

    func testNewsIsWhatJustStartedWaiting() {
        let before = rows("working", "done")
        var after = rows("working", "done", "blocked")
        after[0].state = "done"
        XCTAssertEqual(news(old: before, new: after).map(\.block_id), ["b0", "b2"])
        XCTAssertEqual(news(old: after, new: after), [])
        XCTAssertEqual(news(old: [], new: rows("working")), [])
    }

    func testSizeShrinksToFitTheMenuBar() {
        XCTAssertEqual(fitScale(1.5, rows: 16, barHeight: 33), 1.5)
        XCTAssertEqual(fitScale(2.5, rows: 16, barHeight: 33), 2)
        XCTAssertEqual(fitScale(2, rows: 16, barHeight: 24), 1.5)
        XCTAssertEqual(fitScale(2, rows: 16, barHeight: 10), 1)
    }

    func testABadRowDoesNotHideTheOthers() {
        let line = #"{"rows":[{"session_id":"s","block_id":"b1"},{"session_id":"s","block_id":"b2","state":"done","pid":7.0}]}"#
        XCTAssertEqual(decodeRows(line)?.map(\.block_id), ["b2"])
    }

    func testAnOddDetailDoesNotLoseTheRow() {
        let line = #"{"rows":[{"session_id":"s","block_id":"b1","state":"blocked","progress":"half","pid":3.5,"cwd":7,"title":"Fix"}]}"#
        let row = decodeRows(line)?.first
        XCTAssertEqual(row?.state, "blocked")
        XCTAssertEqual(row?.title, "Fix")
        XCTAssertNil(row?.progress)
        XCTAssertNil(row?.pid)
        XCTAssertNil(row?.cwd)
    }

    func testSeenSurvivesATerminalGoingMissingForAMoment() {
        let list = rows("done", "done")
        let seen: Set = [list[0].key, list[1].key]
        XCTAssertEqual(pruned(seen, rows: [list[1]]), seen, "b0 is only missing")
        var again = list[0]
        again.updated_at = "later"
        XCTAssertEqual(pruned(seen, rows: [again, list[1]]), [list[1].key], "b0 reported again")
        let many = Set((0..<600).map { "x\($0)|done|t" })
        XCTAssertEqual(pruned(many.union(seen), rows: list), seen)
    }

    func testNextWaitingGoesRoundThemAll() {
        let list = rows("blocked", "blocked", "done", "working")
        XCTAssertEqual(nextWaiting(list, after: nil)?.block_id, "b0")
        XCTAssertEqual(nextWaiting(list, after: "b0")?.block_id, "b1")
        XCTAssertEqual(nextWaiting(list, after: "b2")?.block_id, "b0")
        XCTAssertEqual(nextWaiting(list, after: "gone")?.block_id, "b0")
        XCTAssertNil(nextWaiting(rows("working"), after: nil))
    }

    func testNothingIsIdle() {
        XCTAssertEqual(summarize([]), Summary(mood: .idle, count: 0))
    }

    private func rows(_ states: String...) -> [Row] {
        states.enumerated().map { i, state in
            Row(session_id: "s", session: "s", block_id: "b\(i)", window_id: nil,
                label: nil, state: state, kind: nil, app: nil, msg: nil, updated_at: nil)
        }
    }
}
