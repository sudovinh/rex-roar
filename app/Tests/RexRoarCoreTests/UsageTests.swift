import XCTest
@testable import RexRoarCore

final class UsageTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_000_000)

    func testReadsClaudesLimitsFromTheStatusLine() {
        let saved = #"{"five_hour":{"used_percentage":34,"resets_at":1003600},"seven_day":{"used_percentage":12.5,"resets_at":1500000}}"#
        XCTAssertEqual(claudeLimits(Data(saved.utf8), now: now), [
            Limit(name: "5h", percent: 34, resetsAt: Date(timeIntervalSince1970: 1_003_600)),
            Limit(name: "week", percent: 12.5, resetsAt: Date(timeIntervalSince1970: 1_500_000)),
        ])
    }

    func testDropsAClaudeWindowThatHasReset() {
        let saved = #"{"five_hour":{"used_percentage":90,"resets_at":999999},"seven_day":{"used_percentage":12}}"#
        XCTAssertEqual(claudeLimits(Data(saved.utf8), now: now).map(\.name), ["week"])
    }

    func testIgnoresJunk() {
        XCTAssertEqual(claudeLimits(Data("nope".utf8), now: now), [])
        XCTAssertEqual(codexLimits(lines: "nope\n{}\n", now: now), [])
    }

    func testReadsTheLastCodexLimitsInARollout() {
        let rollout = """
        {"timestamp":"1970-01-12T13:40:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":5,"window_minutes":300,"resets_at":1001000}}}}
        {"timestamp":"1970-01-12T13:45:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":20.0,"window_minutes":299,"resets_at":1002000},"secondary":{"used_percent":7.0,"window_minutes":10080,"resets_in_seconds":600}}}}
        {"timestamp":"1970-01-12T13:46:00Z","type":"response_item","payload":{}}
        """
        XCTAssertEqual(codexLimits(lines: rollout, now: now), [
            Limit(name: "5h", percent: 20, resetsAt: Date(timeIntervalSince1970: 1_002_000)),
            // 13:45:00 on 12 Jan 1970 is 999_900 seconds in, plus 600.
            Limit(name: "week", percent: 7, resetsAt: Date(timeIntervalSince1970: 1_000_500)),
        ])
    }

    func testDropsACodexWindowThatHasReset() {
        let rollout = #"{"timestamp":"1970-01-12T13:40:00Z","payload":{"rate_limits":{"primary":{"used_percent":80,"window_minutes":300,"resets_at":999000},"secondary":{"used_percent":7,"window_minutes":10080,"resets_at":1500000}}}}"#
        XCTAssertEqual(codexLimits(lines: rollout, now: now).map(\.name), ["week"])
    }

    func testReadsACodexTimestampWithFractionalSeconds() {
        let rollout = #"{"timestamp":"1970-01-12T13:45:00.250Z","payload":{"rate_limits":{"primary":{"used_percent":7,"window_minutes":300,"resets_in_seconds":600}}}}"#
        XCTAssertEqual(codexLimits(lines: rollout, now: now).first?.resetsAt, Date(timeIntervalSince1970: 1_000_500.25))
    }

    func testAWindowOfUnknownLengthIsStillShown() {
        let rollout = #"{"payload":{"rate_limits":{"primary":{"used_percent":7}}}}"#
        XCTAssertEqual(codexLimits(lines: rollout, now: now).map(\.name), ["limit"])
    }

    func testDescribesALimit() {
        let limit = Limit(name: "5h", percent: 34.4, resetsAt: now + 2 * 3600 + 5 * 60)
        XCTAssertEqual(describe(limit, now: now), "5h 34% · resets in 2h 5m")
        XCTAssertEqual(describe(Limit(name: "week", percent: 3, resetsAt: nil), now: now), "week 3%")
        XCTAssertEqual(describe(Limit(name: "week", percent: 3, resetsAt: now + 3 * 86400 + 7200), now: now), "week 3% · resets in 3d 2h")
    }
}
