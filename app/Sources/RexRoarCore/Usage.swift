import Foundation

/// One usage window of an agent's plan, such as Claude's 5-hour limit.
public struct Limit: Equatable {
    public var name: String
    public var percent: Double
    public var resetsAt: Date?

    public init(name: String, percent: Double, resetsAt: Date?) {
        self.name = name
        self.percent = percent
        self.resetsAt = resetsAt
    }
}

/// Claude Code's `rate_limits`, as `bin/roar-usage` saves them from the status line input.
/// A window whose reset time has passed is over, so it is left out.
public func claudeLimits(_ data: Data, now: Date) -> [Limit] {
    guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
    return [("five_hour", "5h"), ("seven_day", "week")].compactMap { key, name in
        guard let window = saved[key] as? [String: Any], let used = window["used_percentage"] as? Double else { return nil }
        let reset = (window["resets_at"] as? Double).map(Date.init(timeIntervalSince1970:))
        if let reset, reset <= now { return nil }
        return Limit(name: name, percent: used, resetsAt: reset)
    }
}

/// The last `rate_limits` in a Codex rollout file (`~/.codex/sessions/**/rollout-*.jsonl`).
/// A window is named by its length. `resets_in_seconds` counts from the line's timestamp.
/// A window whose reset time has passed is over, so it is left out.
public func codexLimits(lines: String, now: Date) -> [Limit] {
    for line in lines.split(separator: "\n").reversed() {
        guard line.contains("rate_limits"),
              let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let payload = event["payload"] as? [String: Any],
              let limits = payload["rate_limits"] as? [String: Any] else { continue }
        let stamp = (event["timestamp"] as? String).flatMap(timestamp)
        return ["primary", "secondary"].compactMap { key in
            guard let window = limits[key] as? [String: Any], let used = window["used_percent"] as? Double else { return nil }
            let minutes = window["window_minutes"] as? Double ?? 0
            let name = minutes <= 0 ? "limit" : minutes >= 10000 ? "week" : minutes >= 290 && minutes <= 310 ? "5h" : "\(Int(minutes / 60))h"
            var reset = (window["resets_at"] as? Double).map(Date.init(timeIntervalSince1970:))
            if reset == nil, let seconds = window["resets_in_seconds"] as? Double, let stamp { reset = stamp + seconds }
            if let reset, reset <= now { return nil }
            return Limit(name: name, percent: used, resetsAt: reset)
        }
    }
    return []
}

/// "5h 34% · resets in 2h 5m".
public func describe(_ limit: Limit, now: Date) -> String {
    var text = "\(limit.name) \(Int(limit.percent.rounded()))%"
    if let reset = limit.resetsAt, reset > now {
        let minutes = Int(reset.timeIntervalSince(now) / 60)
        let (d, h, m) = (minutes / 1440, minutes % 1440 / 60, minutes % 60)
        text += " · resets in " + (d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m")
    }
    return text
}
