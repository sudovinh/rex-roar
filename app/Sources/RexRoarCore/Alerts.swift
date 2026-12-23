import Foundation

/// Times each agent's turn: from when it is first seen working to when it stops.
public struct TurnClock {
    private var started: [String: Date] = [:]
    /// When each timed terminal was last listed. One missing for a day has closed.
    private var listed: [String: Date] = [:]

    public init() {}

    /// Notes which terminals are working now. Returns how long each terminal that just
    /// stopped worked, by `block_id`: use it for this list only. A turn whose start wasn't
    /// seen has no length. A terminal missing from a list, as while its feed restarts,
    /// keeps its start.
    public mutating func observe(_ rows: [Row], now: Date) -> [String: TimeInterval] {
        var lengths: [String: TimeInterval] = [:]
        for row in rows {
            listed[row.block_id] = now
            if row.state == "working" {
                if started[row.block_id] == nil { started[row.block_id] = now }
            } else if let start = started.removeValue(forKey: row.block_id) {
                lengths[row.block_id] = now.timeIntervalSince(start)
            }
        }
        for (block, at) in listed where now.timeIntervalSince(at) > 86_400 {
            started[block] = nil
            listed[block] = nil
        }
        return lengths
    }
}

/// Someone is at the Mac: it is unlocked, its display is awake, and it had input within
/// ten minutes. Reading a long turn's output means no input for minutes, so the display
/// going to sleep is the usual sign of being away. Without that, a pane on screen isn't
/// being watched.
public func present(idle: TimeInterval, locked: Bool, asleep: Bool) -> Bool {
    !locked && !asleep && idle < 600
}

/// The news worth a sound and a banner. Not the first list from a feed in `quietHosts`
/// ("" for this Mac), which was already waiting; not what you are `looking` at; not a turn
/// shorter than `minimum`; not a pane matching `quietPanes`.
public func alerting(
    _ news: [Row], quietHosts: Set<String>, looking: Set<String>, lengths: [String: TimeInterval], minimum: TimeInterval,
    quietPanes: [String] = []
) -> [Row] {
    news.filter {
        !quietHosts.contains($0.host ?? "") && !looking.contains($0.key) && !quiet($0, patterns: quietPanes)
            && worthTelling($0, lasted: lengths[$0.block_id], minimum: minimum)
    }
}

/// A finished turn shorter than `minimum` seconds isn't worth a sound or a banner: you
/// were probably still there. Anything else is, and so is a turn of unknown length.
public func worthTelling(_ row: Row, lasted: TimeInterval?, minimum: TimeInterval) -> Bool {
    guard row.state == "done", minimum > 0, let lasted else { return true }
    return lasted >= minimum
}

/// The sound for each event, by system sound name. Nil is silent.
public struct Sounds: Equatable {
    public var blocked: String?
    public var error: String?
    public var done: String?
    /// Played instead for any event in an important session.
    public var important: String?

    public init(blocked: String?, error: String?, done: String?, important: String? = nil) {
        self.blocked = blocked
        self.error = error
        self.done = done
        self.important = important
    }

    func sound(_ row: Row) -> String? {
        switch row.state {
        case "blocked": return blocked
        case "error": return error
        case "done": return done
        default: return nil
        }
    }

    /// The one sound to play for `fresh`: an important session's first, then the most
    /// urgent event's.
    public func pick(_ fresh: [Row], important sessions: Set<String>) -> String? {
        if let important, fresh.contains(where: { $0.state != "working" && sessions.contains($0.session ?? "") }) {
            return important
        }
        let order = ["blocked", "error", "done"]
        return fresh.sorted { (order.firstIndex(of: $0.state) ?? 9) < (order.firstIndex(of: $1.state) ?? 9) }
            .lazy.compactMap(sound).first
    }
}

/// A row that has been waiting for you longer than `after` seconds.
public func isStale(_ row: Row, now: Date, after: TimeInterval) -> Bool {
    guard row.state != "working", let stamp = row.updated_at, let then = timestamp(stamp) else { return false }
    return now.timeIntervalSince(then) > after
}

/// Rows from each server, keyed by host label ("" for this Mac), in one list sorted the
/// way the feed sorts: what needs you, then what is ready, then what is busy.
public func mergeRows(_ bySource: [String: [Row]]) -> [Row] {
    bySource.sorted { $0.key < $1.key }.flatMap(\.value).enumerated().sorted { a, b in
        let ra = rank(a.element.state), rb = rank(b.element.state)
        return ra != rb ? ra < rb : a.offset < b.offset
    }.map(\.element)
}
