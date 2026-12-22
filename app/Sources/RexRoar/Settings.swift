import AppKit
import ApplicationServices
import RexRoarCore
import ServiceManagement

/// Settings kept in the app's defaults, and the menus that change them.
extension AppDelegate {
    static let pauseChoices = ["1 Hour", "Until Tomorrow Morning"]
    /// Banners for Finished Turns: the shortest turn that still gets one, in seconds.
    static let turnChoices: [(name: String, seconds: Double)] = [
        ("Always", 0), ("After 30 Seconds", 30), ("After 1 Minute", 60), ("After 5 Minutes", 300),
    ]
    /// The macOS system sounds, by name.
    static let soundNames: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return files.map { ($0 as NSString).deletingPathExtension }.sorted()
    }()

    var defaults: UserDefaults { .standard }

    /// Rex hosts whose agents are shown too, by label.
    var remoteHosts: [String] {
        get { defaults.stringArray(forKey: "hosts") ?? [] }
        set { defaults.set(newValue, forKey: "hosts") }
    }

    /// An index into `HotKey.choices`, stored by name so the list can change.
    var hotKeyChoice: Int {
        get { HotKey.choices.firstIndex { $0.name == defaults.string(forKey: "hotKeyName") } ?? 0 }
        set { defaults.set(HotKey.choices[newValue].name, forKey: "hotKeyName") }
    }

    /// Run once at launch, before the hotkey is used. A new install gets ⌃⌥⌘J. Someone
    /// updating from a version without hotkeys isn't handed a global shortcut unasked.
    func settleHotKey() {
        guard defaults.string(forKey: "hotKeyName") == nil else { return }
        // Early builds stored an index under "hotKey".
        if let old = defaults.object(forKey: "hotKey") as? Int, HotKey.choices.indices.contains(old) {
            hotKeyChoice = old
        } else {
            hotKeyChoice = defaults.bool(forKey: "setUp") ? 0 : 1
        }
        defaults.removeObject(forKey: "hotKey")
    }

    /// Finished turns shorter than this, in seconds, get no sound or banner.
    var minimumTurn: Double {
        get { defaults.double(forKey: "minimumTurn") }
        set { defaults.set(newValue, forKey: "minimumTurn") }
    }

    var pausedUntil: Date? {
        get { defaults.object(forKey: "pausedUntil") as? Date }
        set { defaults.set(newValue, forKey: "pausedUntil") }
    }

    /// False while alerts are paused. The count and colour still change.
    var alertsOn: Bool { (pausedUntil ?? .distantPast) <= Date() }

    /// "" stored means no sound. Nothing stored means the default.
    private func sound(_ key: String, _ fallback: String?) -> String? {
        guard let name = defaults.string(forKey: key) else { return fallback }
        return name.isEmpty ? nil : name
    }

    var sounds: Sounds {
        Sounds(
            blocked: sound("soundBlocked", "Funk"), error: sound("soundError", "Funk"),
            done: sound("soundDone", nil), important: sound("soundImportant", "Glass"))
    }

    /// Sessions whose agents play the important sound, by label.
    var importantSessions: Set<String> {
        get { Set(defaults.stringArray(forKey: "importantSessions") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "importantSessions") }
    }

    // MARK: Settings menu

    /// `detailed` also asks `rex hosts` for the host list, so only as the menu opens.
    func settingsMenu(detailed: Bool = false) -> NSMenu {
        let menu = NSMenu()
        func toggle(_ title: String, _ action: Selector, _ on: Bool, tip: String? = nil) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = on ? .on : .off
            entry.toolTip = tip
            return entry
        }
        func choices(_ title: String, _ names: [String], picked: Int, action: Selector, tag: (Int) -> Int = { $0 }) {
            let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            parent.submenu = NSMenu()
            for (index, name) in names.enumerated() {
                let entry = parent.submenu!.addItem(withTitle: name, action: action, keyEquivalent: "")
                entry.target = self
                entry.tag = tag(index)
                entry.state = index == picked ? .on : .off
            }
        }

        _ = toggle("Sound", #selector(toggleSound), !muted)
        let soundsItem = menu.addItem(withTitle: "Sounds", action: nil, keyEquivalent: "")
        soundsItem.submenu = NSMenu()
        let current = sounds
        for (slot, (title, name)) in [
            ("Blocked", current.blocked), ("Failed", current.error), ("Finished", current.done),
            ("Important Session", current.important),
        ].enumerated() {
            let event = soundsItem.submenu!.addItem(withTitle: title, action: nil, keyEquivalent: "")
            event.submenu = NSMenu()
            event.submenu!.delegate = SoundPreview.shared
            for (index, choice) in (["None"] + Self.soundNames).enumerated() {
                let entry = event.submenu!.addItem(withTitle: choice, action: #selector(pickSound), keyEquivalent: "")
                entry.target = self
                entry.tag = slot * 1000 + index
                entry.representedObject = index == 0 ? nil : choice
                entry.state = (index == 0 ? name == nil : choice == name) ? .on : .off
            }
        }
        let important = menu.addItem(withTitle: "Important Sessions", action: nil, keyEquivalent: "")
        important.submenu = NSMenu()
        important.toolTip = "Agents in these sessions play the Important Session sound."
        let labels = Set(reported.compactMap(\.session)).union(importantSessions).sorted()
        if labels.isEmpty { important.submenu!.addItem(withTitle: "No sessions", action: nil, keyEquivalent: "") }
        for label in labels {
            let entry = important.submenu!.addItem(withTitle: label, action: #selector(toggleImportant), keyEquivalent: "")
            entry.target = self
            entry.representedObject = label
            entry.state = importantSessions.contains(label) ? .on : .off
        }
        menu.addItem(quietPanesItem())
        menu.addItem(updater.checkNowItem())
        menu.addItem(.separator())
        _ = toggle("Banners", #selector(toggleBanners), banners && bannersAllowed)
        choices(
            "Banners for Finished Turns", Self.turnChoices.map(\.name),
            picked: Self.turnChoices.firstIndex { $0.seconds == minimumTurn } ?? 0, action: #selector(pickMinimumTurn))
        // On by default, but nothing is marked until macOS allows it: say so, or it looks
        // like looking at a pane does nothing.
        let trusted = AXIsProcessTrusted()
        _ = toggle(
            quietWhileWatching && !trusted ? "Quiet While You Watch: Allow Accessibility…" : "Quiet While You Watch",
            #selector(toggleQuiet), quietWhileWatching && trusted,
            tip: "No sound or banner for the pane you are looking at in Rex, and it clears from the count. Needs Accessibility permission to read which session Rex shows. After a rebuild, remove Rex Roar from the Accessibility list and add it again.")
        menu.addItem(.separator())
        choices("Jump to Next Waiting Hotkey", HotKey.choices.map(\.name), picked: hotKeyChoice, action: #selector(pickHotKey))
        let hosts = menu.addItem(withTitle: "Remote Hosts", action: nil, keyEquivalent: "")
        hosts.submenu = NSMenu()
        hosts.toolTip = "Show agents on other Rex servers too. Hosts come from `rex hosts`."
        if detailed { refreshHostLabels() }
        let known = Set(hostLabels).union(remoteHosts).sorted()
        if known.isEmpty { hosts.submenu!.addItem(withTitle: "No hosts. Add one with rex hosts add.", action: nil, keyEquivalent: "") }
        for label in known {
            let entry = hosts.submenu!.addItem(withTitle: label, action: #selector(toggleHost), keyEquivalent: "")
            entry.target = self
            entry.representedObject = label
            entry.state = remoteHosts.contains(label) ? .on : .off
        }
        menu.addItem(.separator())
        choices("Size", Self.sizes.map(\.name), picked: Self.sizes.firstIndex { $0.name == sizeName } ?? 1, action: #selector(pickSize))
        _ = toggle("Animate", #selector(toggleAnimate), animates)
        let walk = toggle(
            "Hunt When Idle", #selector(toggleWalk), walks && animates,
            tip: "When no agent needs you, Rex grows legs and hunts small creatures along the menu bar")
        if !animates { walk.action = nil }
        _ = toggle("Launch at Login", #selector(toggleLogin), SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        let restart = menu.addItem(withTitle: "Restart Rex Roar", action: #selector(restartApp), keyEquivalent: "")
        restart.target = self
        restart.toolTip = "Quits and opens the app again, for example after a rebuild or after granting a permission."
        return menu
    }

    /// Reads the labels `rex hosts` lists, off the main thread: it can wait on the home
    /// server. The menu shows the last answer and is rebuilt when a new one differs.
    func refreshHostLabels() {
        struct Hosts: Decodable {
            struct Host: Decodable { var label: String }
            var hosts: [Host]
        }
        DispatchQueue.global().async {
            guard let data = rex(["--timeout", "5s", "hosts", "list", "--json"]),
                  let list = try? JSONDecoder().decode(Hosts.self, from: data) else { return }
            let labels = list.hosts.map(\.label)
            DispatchQueue.main.async {
                guard labels != self.hostLabels else { return }
                self.hostLabels = labels
                self.item.menu = self.menu()
            }
        }
    }

    // MARK: Usage

    /// One line per agent with known plan limits: Claude's from `bin/roar-usage`, Codex's
    /// from its newest rollout file that has them. An old reading says how old.
    func usageItems(now: Date) -> [NSMenuItem] {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Rex Roar/claude-limits.json")
        var lines: [(String, [Limit], Date?)] = []
        if let data = try? Data(contentsOf: support) {
            lines.append(("Claude", claudeLimits(data, now: now), modified(support)))
        }
        // A new session may have no limits yet, so try a few files back.
        for rollout in codexRollouts().prefix(5) {
            guard let text = tail(of: rollout) else { continue }
            let limits = codexLimits(lines: text, now: now)
            if !limits.isEmpty {
                lines.append(("Codex", limits, modified(rollout)))
                break
            }
        }
        return lines.filter { !$0.1.isEmpty }.map { name, limits, at in
            var title = "\(name) · " + limits.map { describe($0, now: now) }.joined(separator: " · ")
            if let at, now.timeIntervalSince(at) > 1800, let age = ago(ISO8601DateFormatter().string(from: at), now: now) {
                title += " · as of \(age) ago"
            }
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.isEnabled = false
            return entry
        }
    }

    private func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// `rollout-*.jsonl` files under `~/.codex/sessions/YYYY/MM/DD` from the last week,
    /// newest first.
    private func codexRollouts() -> [URL] {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        let calendar = Calendar.current
        var found: [URL] = []
        for back in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: Date()) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let folder = root.appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            found += files.filter { $0.lastPathComponent.hasPrefix("rollout-") }
        }
        return found.sorted { (modified($0) ?? .distantPast) > (modified($1) ?? .distantPast) }
    }

    /// The last 256 KB of a file, enough for its last few events.
    private func tail(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > 262_144 ? end - 262_144 : 0)
        return (try? handle.readToEnd()).map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Actions

    /// Opens a fresh copy once this one has quit. A detached shell waits for this process
    /// to exit, so the new copy isn't refused as a second instance.
    @objc func restartApp() {
        // Run outside a .app, as with `swift run`, `open` would show a folder instead.
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return NSSound.beep() }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "restart",
                          String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc func pauseAlerts(_ sender: NSMenuItem) {
        pausedUntil = sender.tag == 0 ? Date() + 3600 : tomorrowMorning(after: Date())
        item.menu = menu()
    }

    @objc func resumeAlerts() {
        pausedUntil = nil
        item.menu = menu()
    }

    @objc func peekFromMenu(_ sender: NSMenuItem) {
        guard let row = rows.first(where: { $0.block_id == sender.representedObject as? String }) else { return }
        openPeek(row)
    }

    /// Opens the Peek window on `row`. One window, reused for the next agent.
    func openPeek(_ row: Row) {
        let name = title(row)
        if let peek {
            peek.show(row, title: name)
        } else {
            let panel = PeekPanel(row: row, title: name) { [weak self] row in self?.jump(to: row) }
            panel.onClose = { [weak self] in self?.peek = nil }
            peek = panel
            panel.show()
        }
    }

    @objc func pickSound(_ sender: NSMenuItem) {
        let slot = sender.tag / 1000, index = sender.tag % 1000
        let key = ["soundBlocked", "soundError", "soundDone", "soundImportant"][slot]
        let name = index == 0 ? "" : Self.soundNames[index - 1]
        defaults.set(name, forKey: key)
        item.menu = menu()
    }

    @objc func toggleImportant(_ sender: NSMenuItem) {
        guard let label = sender.representedObject as? String else { return }
        if importantSessions.contains(label) { importantSessions.remove(label) } else { importantSessions.insert(label) }
        item.menu = menu()
    }

    @objc func pickMinimumTurn(_ sender: NSMenuItem) {
        minimumTurn = Self.turnChoices[sender.tag].seconds
        item.menu = menu()
    }

    @objc func pickHotKey(_ sender: NSMenuItem) {
        if hotKey.use(sender.tag) {
            hotKeyChoice = sender.tag
        } else {
            hotKey.use(hotKeyChoice)
            let alert = NSAlert()
            alert.messageText = "\(HotKey.choices[sender.tag].name) is taken"
            alert.informativeText = "Another app uses that shortcut. Pick another one."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        item.menu = menu()
    }

    @objc func toggleHost(_ sender: NSMenuItem) {
        guard let label = sender.representedObject as? String else { return }
        if remoteHosts.contains(label) {
            remoteHosts.removeAll { $0 == label }
            stopFeed(label)
        } else {
            remoteHosts.append(label)
            startFeed(label)
        }
        item.menu = menu()
    }
}

/// Plays each sound as you hover over it in a Sounds list, stopping the one before.
final class SoundPreview: NSObject, NSMenuDelegate {
    static let shared = SoundPreview()
    private var playing: NSSound?

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        playing?.stop()
        playing = (item?.representedObject as? String).flatMap { NSSound(named: $0) }
        playing?.play()
    }

    func menuDidClose(_ menu: NSMenu) {
        playing?.stop()
        playing = nil
    }
}
