import Foundation

/// A child status record of one terminal, such as a subagent running inside its agent.
public struct Subtask: Decodable, Equatable {
    public var id: String
    public var state: String
    public var title: String?
    public var msg: String?
}

/// The pane that most likely started a helper pane. `status.lua` finds it from labels and
/// tab order, since Rex doesn't record who opened a pane.
public struct Lead: Decodable, Equatable {
    public var block_id: String
    public var window_id: String?
    public var label: String?
    public var tab: String?
    /// True when it is the focused pane of its session's active tab.
    public var focused: Bool?
}

/// An agent and its helpers: panes it started, and tasks in its own pane.
public struct Team: Equatable {
    /// The lead's row, or a stand-in in state `idle` when the lead reports nothing.
    public var lead: Row
    public var helpers: [Row]

    public var key: String { lead.paneKey }
    /// Each helper pane and task, by a key unique in the team, with its state.
    var members: [(key: String, state: String)] {
        helpers.map { ($0.paneKey, $0.state) } + (lead.tasks ?? []).map { ("\(key)#\($0.id)", $0.state) }
    }
    private var states: [String] { members.map(\.state) }
    /// Helpers still going: working or blocked.
    public var active: Int { states.filter(going).count }

    /// The team's most urgent state, the lead's included. Quiet helpers that finished or
    /// failed don't count, as they don't for the badge, unless nothing else would show.
    public func state(hushing patterns: [String] = []) -> String {
        let tasks = (lead.tasks ?? []).map(\.state) + [lead.state]
        let counted = helpers.filter { $0.state == "working" || !hushed($0, patterns) }.map(\.state) + tasks
        let top = counted.min { rank($0) < rank($1) } ?? lead.state
        guard rank(top) == rank("idle") else { return top }
        return (helpers.map(\.state) + tasks).min { rank($0) < rank($1) } ?? top
    }

    /// Such as `3 helpers: 1 blocked, 2 working`.
    public var summary: String {
        let words = [("blocked", "blocked"), ("error", "failed"), ("done", "done"), ("working", "working")]
        let counts = words.compactMap { state, word in
            let n = states.filter { $0 == state }.count
            return n > 0 ? "\(n) \(word)" : nil
        }
        return "\(states.count) helper\(states.count == 1 ? "" : "s"): " + counts.joined(separator: ", ")
    }
}

/// Every team in `rows`, in the order its first row comes. A row with a lead is a helper;
/// a row with tasks leads a team of its own. A lead is looked up in `leads`, all the rows
/// when the menu leaves some out; one with no row gets a stand-in, `idle`: it sits at its
/// prompt while its helpers work.
public func teams(_ rows: [Row], leads: [Row]? = nil) -> [Team] {
    let own = Dictionary((leads ?? rows).map { ($0.paneKey, $0) }, uniquingKeysWith: { first, _ in first })
    var found: [Team] = []
    var at: [String: Int] = [:]
    func team(_ lead: Row) -> Int {
        if let i = at[lead.paneKey] { return i }
        found.append(Team(lead: lead, helpers: []))
        at[lead.paneKey] = found.count - 1
        return found.count - 1
    }
    for row in rows {
        if let lead = row.lead {
            let standIn = Row(
                session_id: row.session_id, session: row.session, block_id: lead.block_id, window_id: lead.window_id,
                label: lead.label, state: "idle", kind: nil, app: nil, msg: nil, updated_at: nil,
                focused: lead.focused, tab: lead.tab, host: row.host)
            found[team(own[standIn.paneKey] ?? standIn)].helpers.append(row)
        }
        if !(row.tasks ?? []).isEmpty { _ = team(row) }
    }
    return found
}

/// The menu's top lines: every row that isn't a helper, then the stand-ins of leads that
/// report nothing. Helpers go under their lead.
public func heads(_ rows: [Row], _ teams: [Team]) -> [Row] {
    let listed = Set(rows.map(\.paneKey))
    return rows.filter { $0.lead == nil } + teams.map(\.lead).filter { !listed.contains($0.paneKey) }
}

/// The row for `block`, or the stand-in of a lead that reports nothing.
public func lookup(_ block: String?, in rows: [Row], _ teams: [Team]) -> Row? {
    rows.first { $0.block_id == block } ?? teams.map(\.lead).first { $0.block_id == block }
}

/// `row` as a banner about `state` showed it, or nil if it has moved on since. A lead that
/// reports nothing is announced as `done`, so its stand-in counts as that.
public func announced(_ row: Row, as state: String?) -> Row? {
    var row = row
    if row.state == "idle", state == "done" { row.state = "done" }
    return row.state == state ? row : nil
}

private func going(_ state: String) -> Bool { state == "working" || state == "blocked" }

/// Notices when a team's helpers have all stopped, to tell you once for the whole team.
public struct TeamWatch {
    private var active: [String: Set<String>] = [:]
    private var started: [String: Date] = [:]
    /// How long each team just announced ran, by its lead's `block_id`, from when its first
    /// helper was seen going: for this list only, like `TurnClock`'s lengths.
    public private(set) var lengths: [String: TimeInterval] = [:]

    public init() {}

    /// The leads to announce as finished: their teams, helpers' helpers included, have none
    /// working or blocked now, and had one in the last list that is still there: a helper
    /// closed or moved to another lead didn't finish. A team first seen finished, as
    /// in a feed's first list, is not news. Only an idle or finished lead is announced: a
    /// working one will finish itself, and a blocked one still needs you. Nor is a helper
    /// leading helpers of its own, whose lead hears of it, nor a lead in a `quiet` pane, or
    /// one whose report is in `looking`.
    public mutating func observe(
        _ teams: [Team], looking: Set<String> = [], quiet patterns: [String] = [], now date: Date = Date()
    ) -> [Row] {
        let byKey = Dictionary(uniqueKeysWithValues: teams.map { ($0.key, $0) })
        // Helpers are strictly less indented than their lead, so this can't loop.
        func members(_ team: Team) -> [(key: String, state: String)] {
            team.members + team.helpers.compactMap { byKey[$0.paneKey] }.flatMap(members)
        }
        let all = Dictionary(uniqueKeysWithValues: teams.map { ($0.key, members($0)) })
        let now = all.mapValues { Set($0.filter { going($0.state) }.map(\.key)) }
        let finished = teams.filter { team in
            let was = active[team.key] ?? []
            return now[team.key]?.isEmpty == true && !was.isDisjoint(with: all[team.key]?.map(\.key) ?? [])
        }
        active = now
        lengths = Dictionary(
            finished.compactMap { team in started[team.key].map { (team.lead.block_id, date.timeIntervalSince($0)) } },
            uniquingKeysWith: { first, _ in first })
        started = started.filter { now[$0.key]?.isEmpty == false }
        for (key, going) in now where !going.isEmpty && started[key] == nil { started[key] = date }
        return finished.filter {
            ["idle", "done"].contains($0.lead.state) && $0.lead.lead == nil && !quiet($0.lead, patterns: patterns) && !looking.contains($0.lead.key)
        }.map {
            var lead = $0.lead
            lead.state = "done"
            lead.msg = nil
            return lead
        }
    }
}
