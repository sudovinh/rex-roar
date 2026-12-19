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

    func testASeenBlockedReportStaysListedButStopsCounting() {
        let all = rows("working", "blocked", "blocked")
        let seen: Set = [all[1].key]
        XCTAssertEqual(summarize(all, seen: seen), Summary(mood: .blocked, count: 1))
        XCTAssertEqual(summarize(Array(all.prefix(2)), seen: seen), Summary(mood: .working, count: 0))
        XCTAssertEqual(waiting(all, seen: seen).map(\.block_id), ["b2"])
    }

    func testANewBlockedReportCountsAgain() {
        var row = rows("blocked")[0]
        let seen: Set = [row.key]
        row.updated_at = "later"
        XCTAssertEqual(summarize([row], seen: seen), Summary(mood: .blocked, count: 1))
    }

    func testAWatchedWorkingRowStillWorks() {
        let row = rows("working")[0]
        XCTAssertEqual(summarize([row], seen: [row.key]), Summary(mood: .working, count: 0))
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

    func testDecodesWhetherThePaneHasFocus() {
        let line = #"{"rows":[{"session_id":"s","block_id":"b1","state":"done","focused":true},{"session_id":"s","block_id":"b2","state":"done"}]}"#
        XCTAssertEqual(decodeRows(line)?.map(\.focused), [true, nil])
    }

    func testYouWatchOnlyTheFocusedPaneOfTheSessionOnScreen() {
        var list = rows("done", "blocked", "done", "done")
        list[0].focused = true
        list[1].focused = true
        list[3].focused = true
        list[3].session = "other"
        XCTAssertEqual(watched(list, session: "s").map(\.block_id), ["b0", "b1"])
        XCTAssertEqual(watched(list, session: nil), [], "Rex not in front, or its title unreadable")
    }

    func testOnlyThisMacsAgentsCanBeWatched() {
        var list = rows("done", "done")
        list[0].focused = true
        list[1].focused = true
        list[1].host = "studio"
        XCTAssertEqual(watched(list, session: "s").map(\.block_id), ["b0"], "a remote session of the same name is not on screen")
    }

    func testTwoSessionsWithTheSameNameAreNotWatched() {
        var list = rows("done", "done")
        list[0].focused = true
        list[1].focused = true
        list[1].session_id = "s2"
        XCTAssertEqual(watched(list, session: "s"), [], "can't tell which one Rex shows")
    }

    func testAnAmbiguousTitleShowsNoSession() {
        XCTAssertEqual(sessionOnScreen(title: "Fix - x - work", sessions: ["work", "x - work"]), "x - work", "a session without agents still counts")
        XCTAssertNil(sessionOnScreen(title: "Fix - work", sessions: ["work", "work"]))
    }

    func testReadsEverySessionNameFromTheFeed() {
        XCTAssertEqual(decodeSessions(#"{"rows":{},"sessions":["a","b"]}"#), ["a", "b"])
        XCTAssertEqual(decodeSessions(#"{"rows":{},"sessions":{}}"#), [], "Lua's empty list")
        XCTAssertNil(decodeSessions(#"{"rows":{}}"#), "an older feed")
    }

    func testPicksThisMacsRexApp() throws {
        let local = #"{"clients":[{"client_id":"c1","info":{"kind":"cli"},"principal":{"transport":"unix","pid":9}},{"client_id":"c2","info":{"kind":"app"},"principal":{"transport":"unix","pid":1797}},{"client_id":"c3","info":{"kind":"app"},"principal":{"transport":"unix","pid":42}}]}"#
        XCTAssertEqual(appClient(Data(local.utf8), remote: false, rexPid: 1797), "c2")
        XCTAssertNil(appClient(Data(local.utf8), remote: false, rexPid: nil), "two apps and no way to tell")
        let remote = #"{"clients":[{"client_id":"own","info":{"kind":"app"},"principal":{"transport":"unix","pid":5}},{"client_id":"me","info":{"kind":"app"},"principal":{"transport":"ssh"}}]}"#
        XCTAssertEqual(appClient(Data(remote.utf8), remote: true, rexPid: 1797), "me", "the remote Mac's own app is not ours")
        let crowded = #"{"clients":[{"client_id":"me","info":{"kind":"app"},"principal":{"transport":"ssh"}},{"client_id":"ipad","info":{"kind":"app"},"principal":{"transport":"ssh"}}]}"#
        XCTAssertNil(appClient(Data(crowded.utf8), remote: true, rexPid: 1797), "two remote apps: don't guess")
    }

    func testFindsTheSessionInRexsWindowTitle() {
        let sessions = ["work", "my - work", "home"]
        XCTAssertEqual(sessionOnScreen(title: "Fix login - work", sessions: sessions), "work")
        XCTAssertEqual(sessionOnScreen(title: "Fix login - my - work", sessions: sessions), "my - work")
        XCTAssertEqual(sessionOnScreen(title: "home", sessions: sessions), "home", "a window with no tab name")
        XCTAssertNil(sessionOnScreen(title: "Settings", sessions: sessions))
    }

    func testASnoozedAgentIsHiddenUntilItIsDue() {
        let list = rows("blocked", "done")
        let now = Date(timeIntervalSince1970: 1000)
        let snoozes = [snoozeKey(list[0]): now + 60]
        XCTAssertEqual(awake(list, snoozes: snoozes, now: now).map(\.block_id), ["b1"])
        XCTAssertEqual(asleep(list, snoozes: snoozes, now: now).map(\.block_id), ["b0"])
        XCTAssertEqual(awake(list, snoozes: snoozes, now: now + 60).map(\.block_id), ["b0", "b1"])
    }

    func testASnoozeEndsWhenItIsDueOrTheAgentMovesOn() {
        let list = rows("blocked", "done")
        let now = Date(timeIntervalSince1970: 1000)
        let snoozes = [snoozeKey(list[0]): now + 60, snoozeKey(list[1]): now - 1]
        XCTAssertEqual(liveSnoozes(snoozes, rows: list, now: now), [snoozeKey(list[0]): now + 60])
        var answered = list[0]
        answered.state = "working"
        XCTAssertEqual(liveSnoozes(snoozes, rows: [answered], now: now), [:], "b0 was answered")
        XCTAssertEqual(liveSnoozes(snoozes, rows: [], now: now).count, 1, "b0 is only missing")
    }

    func testASnoozeOutlastsANewReportOfTheSameState() {
        var row = rows("blocked")[0]
        let now = Date(timeIntervalSince1970: 1000)
        let snoozes = [snoozeKey(row): now + 60]
        row.updated_at = "later"
        XCTAssertEqual(asleep([row], snoozes: snoozes, now: now), [row])
    }

    func testTomorrowMorningIsNineTheNextDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let late = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 23, minute: 30))!
        let early = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 2))!
        let nine = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9))!
        XCTAssertEqual(tomorrowMorning(after: late, calendar: calendar), nine)
        XCTAssertEqual(tomorrowMorning(after: early, calendar: calendar), nine, "after midnight, this morning")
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
