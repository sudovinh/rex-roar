import XCTest
@testable import RexRoarCore

final class TeamsTests: XCTestCase {
    func testHelperPanesGoUnderTheirLead() {
        let rows = [
            row("h1", "blocked", lead: "L"), row("L", "working"), row("h2", "working", lead: "L"), row("x", "done"),
        ]
        let found = teams(rows)
        XCTAssertEqual(found.map(\.lead.block_id), ["L"])
        XCTAssertEqual(found[0].helpers.map(\.block_id), ["h1", "h2"])
        XCTAssertEqual(found[0].lead.state, "working", "the lead's own row")
        XCTAssertEqual(found[0].summary, "2 helpers: 1 blocked, 1 working")
        XCTAssertEqual(found[0].state(), "blocked", "the most urgent of the team")
    }

    func testALeadWithNoStatusStillHeadsItsTeam() {
        let found = teams([row("h1", "done", lead: "L", leadTab: "api")])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].lead.block_id, "L")
        XCTAssertEqual(found[0].lead.state, "idle")
        XCTAssertEqual(found[0].lead.tab, "api")
        XCTAssertEqual(found[0].lead.session_id, "s")
        XCTAssertEqual(found[0].summary, "1 helper: 1 done")
    }

    func testTasksInsideOnePaneAreHelpersToo() {
        var lead = row("L", "working")
        lead.tasks = [Subtask(id: "task/a", state: "working"), Subtask(id: "task/b", state: "error")]
        let found = teams([lead, row("x", "done")])
        XCTAssertEqual(found.map(\.lead.block_id), ["L"])
        XCTAssertEqual(found[0].summary, "2 helpers: 1 failed, 1 working")
        XCTAssertEqual(found[0].active, 1)
    }

    func testTheSameBlockOnTwoHostsIsTwoTeams() {
        var remote = row("h2", "working", lead: "L")
        remote.host = "box"
        XCTAssertEqual(teams([row("h1", "working", lead: "L"), remote]).count, 2)
    }

    func testOneBannerWhenTheLastHelperStops() {
        var watch = TeamWatch()
        XCTAssertEqual(watch.observe(teams([row("h1", "working", lead: "L"), row("h2", "working", lead: "L")])).count, 0)
        XCTAssertEqual(watch.observe(teams([row("h1", "done", lead: "L"), row("h2", "working", lead: "L")])).count, 0)
        let finished = watch.observe(teams([row("h1", "done", lead: "L"), row("h2", "error", lead: "L")]))
        XCTAssertEqual(finished.map(\.block_id), ["L"])
        XCTAssertEqual(finished.map(\.state), ["done"], "announced as the lead finishing")
        XCTAssertEqual(watch.observe(teams([row("h1", "done", lead: "L"), row("h2", "error", lead: "L")])).count, 0, "once")
    }

    func testATeamsBannerFollowsTheShortTurnRule() {
        var watch = TeamWatch()
        let start = Date()
        _ = watch.observe(teams([row("h1", "working", lead: "L")]), now: start)
        _ = watch.observe(teams([row("h1", "working", lead: "L")]), now: start + 10)
        let finished = watch.observe(teams([row("h1", "done", lead: "L")]), now: start + 20)
        XCTAssertEqual(watch.lengths, ["L": 20], "from when its first helper started")
        let tell = { (minimum: TimeInterval) in
            alerting(finished, quietHosts: [], looking: [], lengths: watch.lengths, minimum: minimum)
        }
        XCTAssertEqual(tell(60).count, 0, "a short team run isn't worth a banner")
        XCTAssertEqual(tell(10).count, 1)
    }

    func testAHelperClosedWhileWorkingIsNotAFinish() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("h1", "working", lead: "L"), row("h2", "done", lead: "L")]))
        XCTAssertEqual(watch.observe(teams([row("h2", "done", lead: "L")])).count, 0)
    }

    func testAHelperMovedToAnotherLeadIsNotAFinish() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("h1", "working", lead: "L"), row("h2", "done", lead: "L")]))
        XCTAssertEqual(watch.observe(teams([row("h1", "working", lead: "M"), row("h2", "done", lead: "L")])).count, 0)
    }

    func testAQuietHelperThatFailedDoesNotMoveItsLead() {
        var failed = row("h1", "error", lead: "L")
        failed.label = "↳ tests"
        let team = teams([failed, row("h2", "done", lead: "L")])[0]
        XCTAssertEqual(team.state(), "error")
        XCTAssertEqual(team.state(hushing: ["↳"]), "done", "it doesn't count, so it doesn't move the lead")
        XCTAssertEqual(team.summary, "2 helpers: 1 failed, 1 done", "the summary still says so")
    }

    func testQuietHelpersStillShowTheirTeam() {
        func quiet(_ id: String, _ state: String) -> Row {
            var helper = row(id, state, lead: "L")
            helper.label = "↳ \(id)"
            return helper
        }
        let working = teams([quiet("h1", "working"), quiet("h2", "working")])[0]
        XCTAssertEqual(working.state(hushing: ["↳"]), "working", "a working helper still counts")
        let finished = teams([quiet("h1", "done"), quiet("h2", "error")])[0]
        XCTAssertEqual(finished.state(hushing: ["↳"]), "error", "a lead with nothing else to show keeps its team listed")
    }

    func testAHelperClosedAfterItFinishedDoesNotHoldTheTeam() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("h1", "done", lead: "L"), row("h2", "working", lead: "L")]))
        // The lead closed h1, then h2 finished.
        XCTAssertEqual(watch.observe(teams([row("h2", "done", lead: "L")])).count, 1)
    }

    func testAWorkingLeadAnnouncesItself() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("L", "working"), row("h1", "working", lead: "L")]))
        XCTAssertEqual(watch.observe(teams([row("L", "working"), row("h1", "done", lead: "L")])).count, 0)
    }

    func testALeadYouAreWatchingIsNotAnnounced() {
        var watch = TeamWatch()
        var helper = row("h1", "working", lead: "L")
        helper.lead?.focused = true
        _ = watch.observe(teams([helper]))
        helper.state = "done"
        let found = teams([helper])
        XCTAssertEqual(found[0].lead.focused, true, "the stand-in says it is in front")
        let looking = Set(watched(found.map(\.lead), session: "work").map(\.key))
        XCTAssertEqual(watch.observe(found, looking: looking).count, 0)
    }

    func testABlockedOrQuietLeadIsNotAnnouncedAsFinished() {
        for lead in [row("L", "blocked"), row("L", "done", tab: "↳ x")] {
            var watch = TeamWatch()
            _ = watch.observe(teams([lead, row("h1", "working", lead: "L")]))
            XCTAssertEqual(watch.observe(teams([lead, row("h1", "done", lead: "L")]), quiet: ["↳"]).count, 0, lead.state)
        }
    }

    func testANestedHelperStillWorkingHoldsTheTeam() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("h1", "working", lead: "L"), row("h2", "working", lead: "h1")]))
        XCTAssertEqual(watch.observe(teams([row("h1", "done", lead: "L"), row("h2", "working", lead: "h1")])).count, 0)
        XCTAssertEqual(watch.observe(teams([row("h1", "done", lead: "L"), row("h2", "done", lead: "h1")])).map(\.block_id), ["L"])
    }

    func testALeadLeftOutOfTheMenuIsStillItself() {
        var lead = row("L", "done")
        lead.tasks = [Subtask(id: "t", state: "done")]
        let found = teams([row("h1", "working", lead: "L")], leads: [lead])
        XCTAssertEqual(found[0].lead.state, "done", "not a stand-in")
        XCTAssertEqual(found[0].summary, "2 helpers: 1 done, 1 working")
    }

    func testTheMenuHeadsAreLeadsAndLoneAgents() {
        let rows = [row("h1", "done", lead: "L"), row("x", "working"), row("h2", "working", lead: "M"), row("M", "done")]
        XCTAssertEqual(heads(rows, teams(rows)).map(\.block_id), ["x", "M", "L"])
    }

    func testAStandInLeadCanBeFound() {
        let rows = [row("h1", "done", lead: "L")]
        XCTAssertEqual(lookup("L", in: rows, teams(rows))?.state, "idle")
        XCTAssertEqual(lookup("h1", in: rows, teams(rows))?.state, "done")
        XCTAssertNil(lookup("zz", in: rows, teams(rows)))
    }

    func testSnoozingAStandInLeadsBannerQuietsItsNextOne() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("h1", "working", lead: "L")]))
        let banner = watch.observe(teams([row("h1", "done", lead: "L")]))[0]
        let rows = [row("h1", "done", lead: "L")]
        let found = lookup(banner.block_id, in: rows, teams(rows))!
        let snoozed = announced(found, as: banner.state)!
        let now = Date()
        let snoozes = [snoozeKey(snoozed): now + 3600]
        _ = watch.observe(teams([row("h1", "working", lead: "L")]))
        let again = watch.observe(teams([row("h1", "done", lead: "L")]))
        XCTAssertEqual(again.count, 1)
        XCTAssertEqual(awake(again, snoozes: snoozes, now: now).count, 0)
    }

    func testABannerForAnAgentThatMovedOnSnoozesNothing() {
        XCTAssertNil(announced(row("x", "working"), as: "blocked"))
        XCTAssertNil(announced(row("x", "blocked"), as: "done"))
        XCTAssertEqual(announced(row("x", "error"), as: "error")?.state, "error")
    }

    func testATeamFirstSeenFinishedIsNotNews() {
        var watch = TeamWatch()
        XCTAssertEqual(watch.observe(teams([row("h1", "done", lead: "L")])).count, 0)
    }

    func testABlockedHelperIsNotFinished() {
        var watch = TeamWatch()
        _ = watch.observe(teams([row("h1", "working", lead: "L")]))
        XCTAssertEqual(watch.observe(teams([row("h1", "blocked", lead: "L")])).count, 0)
    }

    func testTheFeedDecodesTasksAndLead() {
        let line = #"{"rows":[{"session_id":"s","block_id":"h","state":"working","tasks":[{"id":"t","state":"done","title":"lint"}],"lead":{"block_id":"L","tab":"api"}}]}"#
        let got = decodeRows(line)?.first
        XCTAssertEqual(got?.tasks, [Subtask(id: "t", state: "done", title: "lint")])
        XCTAssertEqual(got?.lead, Lead(block_id: "L", tab: "api"))
    }

    func testOddTasksDoNotLoseTheRow() {
        let got = decodeRows(#"{"rows":[{"session_id":"s","block_id":"h","state":"done","tasks":{},"lead":7}]}"#)
        XCTAssertEqual(got?.first?.state, "done")
        XCTAssertNil(got?.first?.lead)
    }

    private func row(_ id: String, _ state: String, lead: String? = nil, leadTab: String? = nil, tab: String? = nil) -> Row {
        Row(session_id: "s", session: "work", block_id: id, window_id: nil, label: nil, state: state,
            kind: nil, app: nil, msg: nil, updated_at: nil, tab: tab, lead: lead.map { Lead(block_id: $0, tab: leadTab) })
    }
}
