import Foundation

// What the menu says under each agent: how long it has been in its state, where it is
// working, and how full its context is.

/// An ISO 8601 time, with or without fractional seconds.
public func timestamp(_ stamp: String) -> Date? {
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return precise.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
}

/// "now", "45s", "3m", "2h 5m" or "3d": how long ago `stamp` was. Nil if it can't be read.
public func ago(_ stamp: String?, now: Date) -> String? {
    guard let stamp else { return nil }
    guard let then = timestamp(stamp) else { return nil }
    let seconds = Int(now.timeIntervalSince(then))
    switch seconds {
    case ..<5: return "now"
    case ..<60: return "\(seconds)s"
    case ..<3600: return "\(seconds / 60)m"
    case ..<86400: return seconds % 3600 < 60 ? "\(seconds / 3600)h" : "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    default: return "\(seconds / 86400)d"
    }
}

/// `path` with the home folder written as `~`.
public func shortPath(_ path: String, home: String) -> String {
    path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// The branch checked out in `path` or the nearest folder above it. Nil outside a git
/// repository or on a detached HEAD.
public func gitBranch(at path: String) -> String? {
    var folder = URL(fileURLWithPath: path)
    while folder.path != "/" {
        var git = folder.appendingPathComponent(".git")
        // A worktree's .git is a file that points at the real folder.
        if let pointer = try? String(contentsOf: git, encoding: .utf8), pointer.hasPrefix("gitdir: ") {
            let target = pointer.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            git = URL(fileURLWithPath: target, relativeTo: folder)
        }
        if let head = try? String(contentsOf: git.appendingPathComponent("HEAD"), encoding: .utf8) {
            let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.hasPrefix("ref: refs/heads/") ? String(line.dropFirst(16)) : nil
        }
        folder.deleteLastPathComponent()
    }
    return nil
}

/// A token count the short way: "850", "146k", "1.2M".
public func tokens(_ count: Int) -> String {
    switch count {
    case ..<1000: return "\(count)"
    case ..<999_500: return "\(Int((Double(count) / 1000).rounded()))k"
    default: return String(format: "%.1fM", Double(count) / 1_000_000)
    }
}

/// Reads an agent's context size from its own files, for agents that don't report it.
/// Keyed by the app name the agent gives Rex. Each takes the agent's process id and the
/// home folder, and returns tokens in the context window. To add an agent, add a reader.
public let contextReaders: [String: (Int, URL) -> Int?] = ["claude-code": claudeContext]

/// Claude Code: `~/.claude/sessions/<pid>.json` names the session, and the last reply in
/// its transcript says how many tokens went in.
func claudeContext(pid: Int, home: URL) -> Int? {
    let claude = home.appendingPathComponent(".claude")
    guard let data = try? Data(contentsOf: claude.appendingPathComponent("sessions/\(pid).json")),
        let session = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
        let id = session["sessionId"] as? String, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
    else { return nil }
    let projects = claude.appendingPathComponent("projects")
    for project in (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? [] {
        let transcript = projects.appendingPathComponent(project).appendingPathComponent(id + ".jsonl")
        guard let file = try? FileHandle(forReadingFrom: transcript) else { continue }
        defer { try? file.close() }
        // The answer is near the end, and a transcript can be many megabytes.
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 2_000_000 ? size - 2_000_000 : 0)
        guard let tail = try? file.readToEnd() else { return nil }
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                entry["isSidechain"] as? Bool != true,
                let usage = (entry["message"] as? [String: Any])?["usage"] as? [String: Any],
                let input = usage["input_tokens"] as? Int
            else { continue }
            return input + (usage["cache_read_input_tokens"] as? Int ?? 0)
                + (usage["cache_creation_input_tokens"] as? Int ?? 0)
        }
        return nil
    }
    return nil
}

/// The line under an agent in the menu, such as
/// "Needs permission · 3m · ~/code/app (main) · 146k context".
/// `named` adds the app's name first, for when the title above doesn't show it.
public func details(_ row: Row, now: Date, home: URL, named: Bool = false) -> String {
    var what: String
    switch (row.state, row.kind) {
    case ("blocked", "permission"): what = "Needs permission"
    case ("blocked", "question"): what = "Asked a question"
    case ("blocked", "auth"): what = "Needs a login"
    case ("blocked", _): what = "Blocked"
    case ("error", _): what = "Failed"
    case ("done", _): what = "Finished"
    default: what = "Working"
    }
    if let progress = row.progress, row.state == "working" || row.state == "blocked" { what += " \(progress)%" }
    var parts = [what]
    if named, let app = row.app { parts.insert(app, at: 0) }
    if let time = ago(row.updated_at, now: now) { parts.append(time) }
    if let cwd = row.cwd {
        let branch = gitBranch(at: cwd).map { " (\($0))" } ?? ""
        parts.append(shortPath(cwd, home: home.path) + branch)
    }
    // What the agent reports wins over what we can read from its files.
    if let context = row.context, !context.isEmpty {
        parts.append("\(context) context")
    } else if let app = row.app, let pid = row.pid, let read = contextReaders[app]?(pid, home) {
        parts.append("\(tokens(read)) context")
    }
    return parts.joined(separator: " · ")
}
