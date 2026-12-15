import XCTest

@testable import RexRoarCore

final class DetailsTests: XCTestCase {
    var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    func write(_ text: String, to path: String) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func row(_ json: String) throws -> Row { try JSONDecoder().decode(Row.self, from: Data(json.utf8)) }

    func testAgo() {
        let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
        XCTAssertEqual(ago("2026-12-14T11:59:58.5Z", now: now), "now")
        XCTAssertEqual(ago("2026-12-14T11:59:15Z", now: now), "45s")
        XCTAssertEqual(ago("2026-12-14T03:56:30.372658-08:00", now: now), "3m")
        XCTAssertEqual(ago("2026-12-14T09:55:00Z", now: now), "2h 5m")
        XCTAssertEqual(ago("2026-12-14T10:00:00Z", now: now), "2h")
        XCTAssertEqual(ago("2026-12-11T10:00:00Z", now: now), "3d")
        XCTAssertNil(ago("t1", now: now))
        XCTAssertNil(ago(nil, now: now))
    }

    func testShortPathAndTokens() {
        XCTAssertEqual(shortPath("/Users/a/code", home: "/Users/a"), "~/code")
        XCTAssertEqual(shortPath("/Users/a", home: "/Users/a"), "~")
        XCTAssertEqual(shortPath("/Users/ab/code", home: "/Users/a"), "/Users/ab/code")
        XCTAssertEqual([850, 146_070, 999_700, 1_240_000].map(tokens), ["850", "146k", "1.0M", "1.2M"])
    }

    func testGitBranchLooksUpwardAndFollowsWorktrees() throws {
        try write("ref: refs/heads/feature/x\n", to: "repo/.git/HEAD")
        try write("", to: "repo/src/deep/file")
        XCTAssertEqual(gitBranch(at: home.appendingPathComponent("repo/src/deep").path), "feature/x")
        try write("ref: refs/heads/side\n", to: "repo/.git/worktrees/w/HEAD")
        try write("gitdir: \(home.path)/repo/.git/worktrees/w\n", to: "tree/.git")
        XCTAssertEqual(gitBranch(at: home.appendingPathComponent("tree").path), "side")
        try write("0123abc\n", to: "detached/.git/HEAD")
        XCTAssertNil(gitBranch(at: home.appendingPathComponent("detached").path))
        XCTAssertNil(gitBranch(at: "/"))
    }

    func testClaudeContextIsTheLastMainReply() throws {
        try write(#"{"sessionId":"abc-1"}"#, to: ".claude/sessions/7.json")
        try write(
            """
            {"message":{"usage":{"input_tokens":5,"cache_read_input_tokens":100}}}
            {"message":{"usage":{"input_tokens":2,"cache_read_input_tokens":144281,"cache_creation_input_tokens":1787,"output_tokens":9}}}
            {"isSidechain":true,"message":{"usage":{"input_tokens":1}}}
            {"type":"user","message":{"content":"hi"}}
            not json

            """, to: ".claude/projects/-x/abc-1.jsonl")
        XCTAssertEqual(claudeContext(pid: 7, home: home), 146_070)
        XCTAssertNil(claudeContext(pid: 8, home: home))
        try write(#"{"sessionId":"../../etc"}"#, to: ".claude/sessions/9.json")
        XCTAssertNil(claudeContext(pid: 9, home: home))
    }

    func testDetailsLine() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
        try write("ref: refs/heads/main\n", to: "app/.git/HEAD")
        try write(#"{"sessionId":"abc-1"}"#, to: ".claude/sessions/7.json")
        try write(#"{"message":{"usage":{"input_tokens":84000}}}"#, to: ".claude/projects/-x/abc-1.jsonl")
        let base = #""session_id":"s","block_id":"b","updated_at":"2026-12-14T11:57:00Z","cwd":"\#(home.path)/app""#
        XCTAssertEqual(
            details(try row("{\(base),\"state\":\"blocked\",\"kind\":\"permission\",\"app\":\"claude-code\",\"pid\":7}"), now: now, home: home),
            "Needs permission · 3m · ~/app (main) · 84k context")
        XCTAssertEqual(
            details(try row("{\(base),\"state\":\"working\",\"progress\":40,\"app\":\"pi\",\"pid\":7,\"context\":\"62%\"}"), now: now, home: home, named: true),
            "pi · Working 40% · 3m · ~/app (main) · 62% context")
        XCTAssertEqual(details(try row(#"{"session_id":"s","block_id":"b","state":"done"}"#), now: now, home: home), "Finished")
    }
}
