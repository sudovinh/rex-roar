import Foundation

/// One terminal with a status, as `lua/rex-roar/status.lua` prints it.
public struct Row: Decodable, Equatable {
    public var session_id: String
    public var session: String?
    public var block_id: String
    public var window_id: String?
    public var label: String?
    public var state: String
    public var kind: String?
    public var app: String?
    public var msg: String?
    public var updated_at: String?
    /// The agent's folder, its terminal title, its process, how far along it says it is
    /// (0 to 100), and how full it says its context is. Any may be missing.
    public var cwd: String?
    public var title: String?
    public var pid: Int?
    public var progress: Int?
    public var context: String?
    /// True when it is the focused pane of its session's active tab.
    public var focused: Bool?
    /// The label of the tab it is in.
    public var tab: String?
    /// The Rex host it runs on, by label. Nil for this Mac. Set by the app, not the feed.
    public var host: String?
    /// Its agent's own subagents and background tasks, from child status records.
    public var tasks: [Subtask]?
    /// For a helper pane, the pane that most likely started it.
    public var lead: Lead?

    public var needsYou: Bool { RexRoarCore.needsYou(state) }

    /// Names the terminal across hosts: block ids are only unique on one server.
    public var paneKey: String { "\(host ?? "")|\(block_id)" }

    /// Names this one report. A later report from the same terminal gets a new key.
    public var key: String { "\(block_id)|\(state)|\(updated_at ?? "")" }
}

extension Row {
    enum CodingKeys: String, CodingKey {
        case session_id, session, block_id, window_id, label, state, kind, app, msg, updated_at
        case cwd, title, pid, progress, context, focused, tab, tasks, lead
    }

    /// Only the ids and the state are needed. Any other field that is missing or has the
    /// wrong type is left out, so an odd detail can't lose a blocked agent.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func extra<T: Decodable>(_ key: CodingKeys) -> T? { (try? box.decodeIfPresent(T.self, forKey: key)) ?? nil }
        self.init(
            session_id: try box.decode(String.self, forKey: .session_id), session: extra(.session),
            block_id: try box.decode(String.self, forKey: .block_id), window_id: extra(.window_id),
            label: extra(.label), state: try box.decode(String.self, forKey: .state), kind: extra(.kind),
            app: extra(.app), msg: extra(.msg), updated_at: extra(.updated_at), cwd: extra(.cwd),
            title: extra(.title), pid: extra(.pid), progress: extra(.progress), context: extra(.context),
            focused: extra(.focused), tab: extra(.tab), tasks: extra(.tasks), lead: extra(.lead))
    }
}

public func needsYou(_ state: String) -> Bool { state == "blocked" || state == "error" }

/// Lower sorts first: what needs you, then what is ready, then what is busy, then the rest.
public func rank(_ state: String) -> Int { ["blocked": 1, "error": 1, "done": 2, "working": 3][state] ?? 4 }

/// The rows you are looking at: the focused pane of `session`, the one Rex shows in front.
/// Rex's window shows this Mac's server, so remote rows never count. No session, or two
/// sessions with that name, no rows.
public func watched(_ rows: [Row], session: String?) -> [Row] {
    guard let session else { return [] }
    let named = rows.filter { $0.host == nil && $0.session == session }
    guard Set(named.map(\.session_id)).count == 1 else { return [] }
    return named.filter { $0.focused == true }
}

/// The session a Rex window shows. Its title is `tab - session`, or the session alone.
/// The longest matching label wins, so a label with " - " in it still matches.
/// Pass every session's name, not only those with agents, or a shorter one can match. A
/// name used by two sessions can't be told apart, so it gives nil.
public func sessionOnScreen(title: String, sessions: [String]) -> String? {
    let best = sessions.filter { title == $0 || title.hasSuffix(" - \($0)") }.max { $0.count < $1.count }
    guard let best, sessions.filter({ $0 == best }).count == 1 else { return nil }
    return best
}

// MARK: Snooze

/// Names a snooze. It holds while the terminal stays in this state, through new reports
/// of the same state.
public func snoozeKey(_ row: Row) -> String { "\(row.block_id)|\(row.state)" }

private func isAsleep(_ row: Row, _ snoozes: [String: Date], _ now: Date) -> Bool {
    snoozes[snoozeKey(row)].map { now < $0 } ?? false
}

/// The rows not snoozed right now.
public func awake(_ rows: [Row], snoozes: [String: Date], now: Date) -> [Row] {
    rows.filter { !isAsleep($0, snoozes, now) }
}

/// The rows snoozed right now.
public func asleep(_ rows: [Row], snoozes: [String: Date], now: Date) -> [Row] {
    rows.filter { isAsleep($0, snoozes, now) }
}

/// `snoozes` without the ones that are due or whose terminal has moved to another state.
/// A terminal missing from `rows` keeps its snooze, as with `pruned`.
public func liveSnoozes(_ snoozes: [String: Date], rows: [Row], now: Date) -> [String: Date] {
    let current = Dictionary(rows.map { ($0.block_id, snoozeKey($0)) }, uniquingKeysWith: { first, _ in first })
    return snoozes.filter { key, until in
        guard now < until else { return false }
        guard let block = key.split(separator: "|", maxSplits: 1).first, let latest = current[String(block)] else { return true }
        return latest == key
    }
}

/// 9 AM the next morning. Before 5 AM that is this morning, since you haven't slept yet.
public func tomorrowMorning(after now: Date, calendar: Calendar = .current) -> Date {
    let hour = calendar.component(.hour, from: now)
    let day = hour < 5 ? now : calendar.date(byAdding: .day, value: 1, to: now) ?? now
    return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? now + 12 * 3600
}

/// `seen` without the reports that a terminal has since replaced. A terminal missing from
/// `rows` keeps its entry: one unreadable moment must not make it news again. Past 500
/// entries, only what is listed now is kept.
public func pruned(_ seen: Set<String>, rows: [Row]) -> Set<String> {
    let current = Dictionary(rows.map { ($0.block_id, $0.key) }, uniquingKeysWith: { first, _ in first })
    let kept = seen.filter { key in
        guard let block = key.split(separator: "|", maxSplits: 1).first, let now = current[String(block)] else { return true }
        return now == key
    }
    return kept.count > 500 ? kept.intersection(current.values) : kept
}

public enum Mood: Equatable { case idle, working, done, blocked }

public struct Summary: Equatable {
    public var mood: Mood
    /// Terminals that are blocked, failed or finished.
    public var count: Int

    public init(mood: Mood, count: Int) {
        self.mood = mood
        self.count = count
    }
}

private struct Feed: Decodable {
    var rows: [Row]

    enum CodingKeys: CodingKey { case rows }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        // Lua has one table type, so an empty list arrives as `{}`.
        // A row that can't be read is dropped, so it can't hide the others.
        rows = ((try? box.decode([Lossy].self, forKey: .rows)) ?? []).compactMap(\.row)
    }

    private struct Lossy: Decodable {
        var row: Row?
        init(from decoder: Decoder) { row = try? Row(from: decoder) }
    }
}

/// The rows in one line of the feed, or nil when the line is something else `rex do` printed.
public func decodeRows(_ line: String) -> [Row]? {
    guard line.hasPrefix("{") else { return nil }
    return (try? JSONDecoder().decode(Feed.self, from: Data(line.utf8)))?.rows
}

/// Every session's name in one line of the feed, agents or not. Nil from a feed too old
/// to send them.
public func decodeSessions(_ line: String) -> [String]? {
    struct Names: Decodable {
        var sessions: [String]?
        enum CodingKeys: CodingKey { case sessions }
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            guard box.contains(.sessions) else { return }
            // Lua's empty list arrives as `{}`.
            sessions = (try? box.decode([String].self, forKey: .sessions)) ?? []
        }
    }
    guard line.hasPrefix("{") else { return nil }
    return (try? JSONDecoder().decode(Names.self, from: Data(line.utf8)))?.sessions
}

/// The Rex app to show a session in, from `rex client ls --json`. On this Mac it is the
/// app whose process is `rexPid`. On a remote server it is the one app connected from
/// elsewhere, so the remote Mac's own app isn't driven; with more than one, nil.
public func appClient(_ data: Data, remote: Bool, rexPid: Int?) -> String? {
    struct Clients: Decodable {
        struct Client: Decodable {
            struct Info: Decodable { var kind: String? }
            struct Principal: Decodable { var transport: String?; var pid: Int? }
            var client_id: String
            var info: Info?
            var principal: Principal?
        }
        var clients: [Client]
    }
    guard let list = try? JSONDecoder().decode(Clients.self, from: data) else { return nil }
    let apps = list.clients.filter { $0.info?.kind == "app" }
    if !remote, let rexPid, let mine = apps.first(where: { $0.principal?.pid == rexPid }) { return mine.client_id }
    let candidates = remote ? apps.filter { $0.principal?.transport != "unix" } : apps
    return candidates.count == 1 ? candidates[0].client_id : nil
}

/// The rows still worth showing once you have looked at the ones in `seen`. A finished or
/// failed agent has nothing more to say, so looking clears it. A blocked one stays listed until
/// it is answered, though `summarize` stops counting it, and a working one until it stops.
public func unseen(_ rows: [Row], seen: Set<String>) -> [Row] {
    rows.filter { !(($0.state == "done" || $0.state == "error") && seen.contains($0.key)) }
}

/// The reports worth telling you about: agents that became blocked, failed or finished
/// since `old`. An agent that only started working is not news.
public func news(old: [Row], new: [Row]) -> [Row] {
    let known = Set(old.map(\.key))
    return new.filter { $0.state != "working" && !known.contains($0.key) }
}

/// Points per sprite pixel: the largest no bigger than `wanted` at which `rows` sprite
/// pixels fit in a menu bar `barHeight` points tall. Steps down by half a point, which
/// stays sharp on a Retina screen, and never goes below 1.
public func fitScale(_ wanted: Double, rows: Int, barHeight: Double) -> Double {
    var points = wanted
    while points > 1, Double(rows) * points > barHeight { points -= 0.5 }
    return max(points, 1)
}

/// The agent Jump to Next Waiting goes to: the first one that isn't working, or the one
/// after the terminal it went to `last` time, so repeated presses go round them all.
public func nextWaiting(_ rows: [Row], after last: String?, quiet patterns: [String] = []) -> Row? {
    let waiting = rows.filter { $0.state != "working" && !hushed($0, patterns) }
    guard let at = waiting.firstIndex(where: { $0.block_id == last }) else { return waiting.first }
    return waiting[(at + 1) % waiting.count]
}

/// The rows that count toward the number and mood. A blocked report you have looked at
/// stays listed, since it still waits on you, but no longer counts. A new report counts.
/// A quiet pane's finish or failure doesn't count; see `hushed`.
public func waiting(_ rows: [Row], seen: Set<String>, quiet patterns: [String] = []) -> [Row] {
    rows.filter { $0.state != "working" && !seen.contains($0.key) && !hushed($0, patterns) }
}

public func summarize(_ rows: [Row], seen: Set<String> = [], quiet patterns: [String] = []) -> Summary {
    let counted = waiting(rows, seen: seen, quiet: patterns)
    let blocked = counted.filter(\.needsYou).count
    let done = counted.filter { $0.state == "done" }.count
    let mood: Mood =
        blocked > 0 ? .blocked : done > 0 ? .done : rows.contains { $0.state == "working" } ? .working : .idle
    return Summary(mood: mood, count: blocked + done)
}
