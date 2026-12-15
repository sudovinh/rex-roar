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

    public var needsYou: Bool { state == "blocked" || state == "error" }

    /// Names this one report. A later report from the same terminal gets a new key.
    public var key: String { "\(block_id)|\(state)|\(updated_at ?? "")" }
}

extension Row {
    enum CodingKeys: String, CodingKey {
        case session_id, session, block_id, window_id, label, state, kind, app, msg, updated_at
        case cwd, title, pid, progress, context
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
            title: extra(.title), pid: extra(.pid), progress: extra(.progress), context: extra(.context))
    }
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

/// The rows still worth showing once you have looked at the ones in `seen`. A finished or
/// failed agent has nothing more to say, so looking clears it. A blocked one stays until it
/// is answered, and a working one until it stops.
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
public func nextWaiting(_ rows: [Row], after last: String?) -> Row? {
    let waiting = rows.filter { $0.state != "working" }
    guard let at = waiting.firstIndex(where: { $0.block_id == last }) else { return waiting.first }
    return waiting[(at + 1) % waiting.count]
}

public func summarize(_ rows: [Row]) -> Summary {
    let blocked = rows.filter(\.needsYou).count
    let done = rows.filter { $0.state == "done" }.count
    let mood: Mood =
        blocked > 0 ? .blocked : done > 0 ? .done : rows.contains { $0.state == "working" } ? .working : .idle
    return Summary(mood: mood, count: blocked + done)
}
