import Foundation

/// Characters Rex labels can start with that don't show, such as the zero-width space
/// some tools put before a subagent's tab name. Keep in step with `INVISIBLE` in status.lua.
private let invisible: Set<Character> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"]

/// A label without its invisible characters and leading spaces.
private func plain(_ label: String) -> Substring {
    let shown = String(label.filter { !invisible.contains($0) })
    return shown.drop { $0.isWhitespace }
}

/// True when the row's pane or tab label starts with one of `patterns`, as with a
/// subagent's `↳ name` tab. A quiet pane makes no sound or banner. Blank patterns match
/// nothing, so an empty list turns it off.
public func quiet(_ row: Row, patterns: [String]) -> Bool {
    let wanted = patterns.map(plain).filter { !$0.isEmpty }
    guard !wanted.isEmpty else { return false }
    return [row.label, row.tab].compactMap { $0 }.map(plain).contains { label in
        wanted.contains { label.hasPrefix($0) }
    }
}

/// A quiet pane that finished or failed: it neither counts nor is jumped to. A blocked
/// one still counts, since it holds up the work that started it.
public func hushed(_ row: Row, _ patterns: [String]) -> Bool {
    row.state != "blocked" && quiet(row, patterns: patterns)
}
