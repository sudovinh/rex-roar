import AppKit
import RexRoarCore

/// Settings → Quiet Panes: label patterns for panes that make no sound or banner, such as
/// subagents' `↳ name` tabs.
extension AppDelegate {
    /// Nothing stored means the default, `↳`. An empty list turns it off.
    var quietPanes: [String] {
        get { defaults.stringArray(forKey: "quietPanes") ?? ["↳"] }
        set { defaults.set(newValue, forKey: "quietPanes") }
    }

    func quietPanesItem() -> NSMenuItem {
        let patterns = quietPanes
        let entry = NSMenuItem(
            title: patterns.isEmpty ? "Quiet Panes…" : "Quiet Panes: \(patterns.joined(separator: ", "))…",
            action: #selector(editQuietPanes), keyEquivalent: "")
        entry.target = self
        entry.toolTip = "Panes or tabs whose label starts with one of these make no sound or banner. "
            + "Their finishes and failures don't count; a blocked one still does."
        return entry
    }

    @objc func editQuietPanes() {
        let alert = NSAlert()
        alert.messageText = "Quiet Panes"
        alert.informativeText = """
            Panes or tabs whose label starts with one of these, separated by commas, make no sound or banner. \
            They stay in the menu, dimmed. A blocked one still counts. Leave it empty to turn this off.
            """
        let field = NSTextField(string: quietPanes.joined(separator: ", "))
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let patterns = field.stringValue.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard patterns != quietPanes else { return }
        quietPanes = patterns
        // The feeds group helpers by these patterns, so they start again with the new ones.
        for host in feeds.keys {
            stopFeed(host)
            startFeed(host)
        }
        render(old: rows)
    }
}
