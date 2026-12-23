import AppKit
import ApplicationServices
import RexRoarCore
import ServiceManagement
import UserNotifications

let rexBundleID = "com.superlogical.rex"

/// The `rex` CLI. A menu bar app doesn't get the shell's PATH, so look where Rex installs it.
func findRex() -> URL? {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let candidates = [
        "\(home)/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
        "/usr/local/bin/rex",
        "/opt/homebrew/bin/rex",
        "\(home)/.local/bin/rex",
    ]
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
}

/// Runs `rex` and returns what it printed, or nil when it failed. `host` is a Rex host's
/// label; nil is this Mac's server.
@discardableResult
func rex(_ args: [String], host: String? = nil) -> Data? {
    guard let rexURL = findRex() else { return nil }
    let process = Process()
    process.executableURL = rexURL
    process.arguments = ["--autostart=false"] + (host.map { ["-S", $0] } ?? []) + args
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// What is shown: every status except the finished and failed ones you have looked at.
    var rows: [Row] = []
    var reported: [Row] = []
    /// Kept across restarts, so quitting doesn't bring back what you already looked at.
    var seen = Set(UserDefaults.standard.stringArray(forKey: "seen") ?? []) {
        didSet { UserDefaults.standard.set(Array(seen), forKey: "seen") }
    }
    /// Keys of the rows you are looking at in Rex right now. They make no sound or banner.
    var looking = Set<String>()
    /// When each snooze ends, by `snoozeKey`. Kept across restarts.
    var snoozes: [String: Date] = (UserDefaults.standard.dictionary(forKey: "snoozes") as? [String: Double] ?? [:])
        .mapValues(Date.init(timeIntervalSince1970:)) {
        didSet { UserDefaults.standard.set(snoozes.mapValues(\.timeIntervalSince1970), forKey: "snoozes") }
    }
    /// The Rex session in front, when Quiet While You Watch can read it.
    var onScreen: String?
    /// Waiting rows hidden by a snooze.
    var snoozed: [Row] = []
    /// Fires when the next snooze ends.
    var wakeTimer: Timer?
    let updater = Updater()
    /// One feed per server, keyed by host label, "" for this Mac.
    var feeds: [String: Process] = [:]
    /// The last list each feed printed.
    var bySource: [String: [Row]] = [:]
    /// Feeds that have printed a list since they started. A feed's first list was already
    /// waiting, so it is not news.
    var primedSources = Set<String>()
    /// Seconds before each feed is started again. Doubles while it keeps failing.
    var retryDelays: [String: Double] = [:]
    /// Times each turn, so a quick finish can stay quiet.
    var clock = TurnClock()
    /// Notices when a team's helpers have all stopped.
    var teamWatch = TeamWatch()
    /// The teams in `reported`.
    var crews: [Team] = []
    /// Every session's name on this Mac's server, agents or not, from the feed.
    var localSessions: [String]?
    /// Terminals with a banner up. Their banner goes when they start working again.
    var bannered = Set<String>()
    /// The labels `rex hosts` listed last, for Settings → Remote Hosts.
    var hostLabels: [String] = []
    var peek: PeekPanel?
    lazy var hotKey = HotKey { [weak self] in self?.jumpToNext() }
    lazy var critter = Critter(glyph: rexGlyph())
    var animator = Animator()
    var mood = Mood.idle
    var frames: Timer?
    /// When a Test Roar ends. Until then the logo acts blocked.
    var testUntil = Date.distantPast
    let walker = Walker()
    let preyWalker = Walker(clickable: false)
    /// `RexRoar --hunt` hunts straight away whatever the agents are doing, with short rests,
    /// and prints where Rex is. For trying the hunt out.
    static let demoHunt = CommandLine.arguments.contains("--hunt")
    var wander = demoHunt ? Wander(firstRest: 8, rests: 40...80) : Wander()
    /// Set by a click on the walking critter, to send it home.
    var calledHome = false

    /// Off holds the logo still: colour and badge only, and no walk.
    var animates: Bool {
        get { !UserDefaults.standard.bool(forKey: "still") }
        set { UserDefaults.standard.set(!newValue, forKey: "still") }
    }

    var banners: Bool {
        get { !UserDefaults.standard.bool(forKey: "noBanners") }
        set { UserDefaults.standard.set(!newValue, forKey: "noBanners") }
    }

    /// True once a feed has printed a list, false again when all have stopped. A stopped
    /// feed must not look like "nothing is running".
    var connected: Bool { !primedSources.isEmpty }
    /// The terminal Jump to Next Waiting last went to.
    var lastJump: String?
    /// Jump to Next Waiting was asked for before the feed's first list, as happens when
    /// the action has to launch the app.
    var pendingNext = false
    /// What macOS says: may this app show banners? Asked again each time the menu opens.
    var bannersAllowed = false
    /// The last frame drawn, so an unchanged one isn't drawn again.
    var drawn: (pose: Pose, scale: CGFloat, look: NSAppearance.Name?)?

    /// Points per sprite pixel, as picked in the Size menu. Nudge Lamp's sizes.
    static let sizes: [(name: String, points: Double)] = [("Small", 1), ("Medium", 1.5), ("Large", 2), ("Extra Large", 2.5)]
    /// Stored by name, so the points behind a name can change later.
    var sizeName: String {
        get { UserDefaults.standard.string(forKey: "size") ?? "Medium" }
        set { UserDefaults.standard.set(newValue, forKey: "size") }
    }
    var size: Double { Self.sizes.first { $0.name == sizeName }?.points ?? 1.5 }

    var walks: Bool {
        get { UserDefaults.standard.bool(forKey: "walks") }
        set { UserDefaults.standard.set(newValue, forKey: "walks") }
    }

    /// On by default, but it does nothing until macOS lets the app read Rex's window title.
    var quietWhileWatching: Bool {
        get { !UserDefaults.standard.bool(forKey: "loudWhileWatching") }
        set { UserDefaults.standard.set(!newValue, forKey: "loudWhileWatching") }
    }

    /// The session Rex shows, read from the title of its front window, while Rex is the
    /// front app and someone is at the Mac. Needs Accessibility permission. Nil when any of
    /// that is missing.
    func rexSessionOnScreen() -> String? {
        guard quietWhileWatching, AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == rexBundleID
        else { return nil }
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = session?["CGSSessionScreenIsLocked"] as? Bool ?? false
        guard present(idle: idle, locked: locked, asleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0) else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        // Asked every second on the main thread: a hung Rex mustn't hang this app.
        AXUIElementSetMessagingTimeout(app, 0.25)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
              let title = title as? String else { return nil }
        // An older feed sends no session names: use the local agents' sessions.
        let names = localSessions ?? Array(Set(reported.filter { $0.host == nil }.compactMap(\.session)))
        return sessionOnScreen(title: title, sessions: names)
    }

    var muted: Bool {
        get { UserDefaults.standard.bool(forKey: "muted") }
        set { UserDefaults.standard.set(newValue, forKey: "muted") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        walker.onClick = { [weak self] in self?.calledHome = true }
        UNUserNotificationCenter.current().delegate = self
        let peek = UNNotificationAction(identifier: "peek", title: "Peek & Reply", options: [.foreground])
        let snooze = UNNotificationAction(identifier: "snooze", title: "Snooze 1 Hour")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "agent", actions: [peek, snooze], intentIdentifiers: [])
        ])
        // Switching sessions inside Rex tells the server nothing, so look at Rex's title
        // once a second. Moving focus within a session comes through the feed.
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.connected, self.rexSessionOnScreen() != self.onScreen else { return }
            self.refresh()
        }
        RunLoop.main.add(watch, forMode: .common)
        settleHotKey()
        // Taken now, perhaps free next launch: keep the choice.
        hotKey.use(hotKeyChoice)
        checkBannerPermission()
        render(old: [])
        for host in [""] + remoteHosts { startFeed(host) }
        if !UserDefaults.standard.bool(forKey: "setUp") { runSetup() }
        updater.start()
    }

    func applicationWillTerminate(_ note: Notification) {
        for feed in feeds.values {
            feed.terminationHandler = nil
            feed.terminate()
        }
    }

    // MARK: Feed

    /// Starts the feed for `host`, "" for this Mac.
    func startFeed(_ host: String) {
        let script = ProcessInfo.processInfo.environment["REX_ROAR_FEED"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("feed.lua").path
        guard let rexURL = findRex(), let script else { return retryFeed(host) }
        let process = Process()
        process.executableURL = rexURL
        // The feed finds each helper pane's lead from the Quiet Panes patterns.
        let args = (try? JSONSerialization.data(withJSONObject: ["helpers": quietPanes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        process.arguments = ["--autostart=false"] + (host.isEmpty ? [] : ["-S", host]) + ["do", script, "--all", "--args", args]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        var buffer = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            // End of output. Left set, the handler would be called again at once, forever.
            if data.isEmpty { return handle.readabilityHandler = nil }
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                buffer.removeSubrange(...newline)
                guard let rows = decodeRows(line) else { continue }
                let sessions = decodeSessions(line)
                DispatchQueue.main.async {
                    // A line read just before this feed was stopped or replaced is old.
                    guard let self, self.feeds[host] === process else { return }
                    self.receive(rows, sessions: sessions, from: host)
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self, self.feeds[host] === process else { return }
                self.feeds[host] = nil
                // What the restarted feed lists first was already waiting: not news.
                self.receive(nil, from: host)
                self.retryFeed(host)
            }
        }
        guard (try? process.run()) != nil else { return retryFeed(host) }
        feeds[host] = process
    }

    /// The server may not be running yet, or may have restarted. A remote host that has
    /// been turned off is not retried.
    func retryFeed(_ host: String) {
        let delay = retryDelays[host] ?? 5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.feeds[host] == nil, host.isEmpty || self.remoteHosts.contains(host) else { return }
            self.startFeed(host)
        }
        retryDelays[host] = min(delay * 2, 60)
    }

    func stopFeed(_ host: String) {
        let feed = feeds.removeValue(forKey: host)
        feed?.terminationHandler = nil
        (feed?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        feed?.terminate()
        receive(nil, from: host)
    }

    /// A list from one feed, or nil when it has stopped.
    func receive(_ list: [Row]?, sessions: [String]? = nil, from host: String) {
        let first = !primedSources.contains(host)
        if host.isEmpty { localSessions = list == nil ? nil : sessions }
        if let list {
            bySource[host] = list.map { var row = $0; row.host = host.isEmpty ? nil : host; return row }
            retryDelays[host] = 5
        } else {
            bySource[host] = nil
        }
        refresh(quiet: first ? [host] : [])
        if list != nil { primedSources.insert(host) } else { primedSources.remove(host) }
        if list != nil, pendingNext {
            pendingNext = false
            jumpToNext()
        }
    }

    /// Works out what to show from every feed's last list. Rows from a feed in `quiet`
    /// make no sound or banner.
    func refresh(quiet: Set<String> = []) {
        let old = rows
        let new = mergeRows(bySource)
        reported = new
        let now = Date()
        let lengths = clock.observe(new, now: now)
        crews = teams(new)
        // Working again, or the team of a lead that reports nothing going again: its last
        // banner is out of date.
        let busy = (new.filter { $0.state == "working" } + crews.filter { $0.active > 0 && $0.lead.state == "idle" }.map(\.lead))
            .map(\.block_id).filter { bannered.contains($0) }
        if !busy.isEmpty {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: busy)
            bannered.subtract(busy)
        }
        // What you are looking at in Rex is seen as it happens, and its banner goes.
        onScreen = rexSessionOnScreen()
        let watching = watched(new, session: onScreen)
        looking = Set(watching.map(\.key))
        if !watching.isEmpty {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: watching.map(\.block_id))
        }
        // A lead that reports nothing is only in its team, so look for it there too.
        let leadsWatched = watched(crews.map(\.lead), session: onScreen)
        let leadsInFront = Set(leadsWatched.map(\.key))
        if !leadsWatched.isEmpty {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: leadsWatched.map(\.block_id))
        }
        let finished = awake(
            teamWatch.observe(crews, looking: looking.union(leadsInFront), quiet: quietPanes, now: now), snoozes: snoozes, now: now)
        let kept = pruned(seen, rows: new).union(looking)
        if kept != seen { seen = kept }
        // A snooze that ran out is news, even in a feed's first list after a reconnect.
        let woke = Set(snoozes.filter { $0.value <= now }.map(\.key))
        let left = liveSnoozes(snoozes, rows: new, now: now)
        if left != snoozes { snoozes = left }
        let shown = unseen(new, seen: seen)
        rows = awake(shown, snoozes: snoozes, now: now)
        snoozed = asleep(shown, snoozes: snoozes, now: now)
        scheduleWake()
        render(old: old, quiet: quiet, lengths: lengths, woke: woke, finished: finished)
    }

    // MARK: Drawing

    func render(
        old: [Row], quiet: Set<String> = [""], lengths: [String: TimeInterval] = [:], woke: Set<String> = [], finished: [Row] = []
    ) {
        guard let button = item.button else { return }
        let now = summarize(rows, seen: seen, quiet: quietPanes)
        mood = now.mood
        button.title = now.count > 0 ? " \(now.count)" : ""
        button.setAccessibilityLabel("Rex Roar: \(now.count) waiting")
        item.menu = menu()

        // A snoozed row that wakes up is news again. One you are looking at is not, nor is
        // a turn that finished quickly.
        let latest = news(old: old, new: rows)
        let panes = quietPanes
        let fresh = alerting(latest, quietHosts: quiet, looking: looking, lengths: lengths, minimum: minimumTurn, quietPanes: panes)
            + latest.filter {
                woke.contains(snoozeKey($0)) && quiet.contains($0.host ?? "") && !looking.contains($0.key)
                    && !RexRoarCore.quiet($0, patterns: panes)
            }
        // A team whose helpers have all stopped gets one banner, as its lead finishing, by
        // the same rules as a turn, unless the lead has news of its own, told or not.
        let teamLengths = teamWatch.lengths
        let finished = alerting(
            finished, quietHosts: quiet, looking: looking, lengths: teamLengths, minimum: minimumTurn, quietPanes: panes
        ).filter { lead in !latest.contains { $0.paneKey == lead.paneKey } }
        if alertsOn, !muted, let name = sounds.pick(fresh + finished, important: importantSessions) { NSSound(named: name)?.play() }
        if alertsOn, banners { (fresh + finished).forEach { notify($0, lasted: teamLengths[$0.block_id] ?? lengths[$0.block_id]) } }
        if frames == nil {
            let timer = Timer(timeInterval: 1 / Critter.fps, repeats: true) { [weak self] _ in self?.step() }
            // Common mode keeps it running while the menu is open.
            RunLoop.main.add(timer, forMode: .common)
            frames = timer
            step()
        }
    }

    /// Draws the next frame. With Animate off or Reduce Motion on, the logo holds each
    /// mood's first frame.
    func step() {
        let showing = Date() < testUntil ? Mood.blocked : mood
        let still = !animates || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Whole or half points per sprite pixel stay sharp on a Retina screen.
        // The slot's window is the real bar height. It is taller on a Mac with a notch.
        let bar = item.button?.window?.frame.height ?? NSStatusBar.system.thickness
        let scale = CGFloat(fitScale(size, rows: Critter.rows, barHeight: bar))
        var pose = still ? Loop.loops(for: showing)[0].pose(at: 0) : animator.next(showing)

        // The walk. It needs the slot's place on screen, which exists once the item is shown.
        if let slot = item.button?.window, let screen = slot.screen, walks || Self.demoHunt || !wander.isHome {
            let width = CGFloat(Critter.columns) * scale, height = CGFloat(Critter.rows) * scale
            let home = slot.frame.midX - width / 2
            // The whole menu bar, as Nudge Lamp does. Behind a camera notch nothing can be
            // drawn, so that stretch is a tunnel Rex hurries through.
            let left = screen.frame.minX, right = screen.frame.maxX - width
            var tunnel: ClosedRange<Double>?
            if let before = screen.auxiliaryTopLeftArea?.maxX, let after = screen.auxiliaryTopRightArea?.minX, before < after {
                tunnel = (before - width / 2)...(after - width / 2)
            }
            let quiet = Self.demoHunt && !calledHome
                || walks && !still && !calledHome && (showing == .idle || showing == .working)
            var rng = SystemRandomNumberGenerator()
            let frame = wander.step(
                home: home, range: min(left, home)...max(right, home), tunnel: tunnel, stride: 3 * scale, mayWalk: quiet, using: &rng)
            if wander.isHome { calledHome = false }
            if Self.demoHunt {
                FileHandle.standardError.write(Data("\(wander.phase) rex=\(Int(frame.x)) prey=\(frame.prey.map { String(Int($0.x)) } ?? "-") home=\(Int(home)) range=\(Int(left))...\(Int(right))\n".utf8))
            }
            if let prey = frame.prey {
                // Prey stands on the same ground as Rex's feet.
                preyWalker.show(
                    Prey.image(prey, tick: frame.tick, scale: scale),
                    at: NSPoint(x: prey.x, y: slot.frame.midY - height / 2))
            } else {
                preyWalker.hide()
            }
            if frame.away {
                walker.show(
                    critter.image(.walking(frame, mood: showing), scale: scale, appearance: item.button?.effectiveAppearance),
                    at: NSPoint(x: frame.x, y: slot.frame.midY - height / 2))
                pose = Pose(ghost: true)
            } else {
                walker.hide()
                if frame.legs { pose = .walking(frame, mood: showing) }
            }
        } else {
            // Not hunting, or the slot has no screen: nothing may stay drawn over the bar.
            walker.hide()
            preyWalker.hide()
        }
        // The body takes the menu bar's text colour, which changes with the bar's look.
        let look = item.button?.effectiveAppearance
        let name = look?.bestMatch(from: [.darkAqua, .aqua])
        if drawn?.pose != pose || drawn?.scale != scale || drawn?.look != name {
            item.button?.image = critter.image(pose, scale: scale, appearance: look)
            drawn = (pose, scale, name)
        }
    }

    // MARK: Banners

    /// A banner for one agent. Clicking it goes to the agent's pane. It makes no sound of
    /// its own: the Sound switch covers that.
    func notify(_ row: Row, lasted: TimeInterval? = nil) {
        let content = UNMutableNotificationContent()
        let who = [row.host, row.session, row.app].compactMap { $0 }.joined(separator: " · ")
        content.title = row.state == "done" ? "\(who) finished" : row.state == "error" ? "\(who) failed" : "\(who) needs you"
        // A lead's banner says how its helpers did.
        let crew = crews.first { $0.key == row.paneKey }
        content.body = [row.msg, crew?.summary].compactMap { $0 }.joined(separator: "\n")
        if let lasted, row.state == "done" {
            content.subtitle = "after \(Duration.seconds(lasted).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))"
        }
        content.userInfo = ["block_id": row.block_id, "state": row.state]
        content.categoryIdentifier = "agent"
        // One banner per terminal: a newer one replaces the last.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: row.block_id, content: content, trigger: nil))
        bannered.insert(row.block_id)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let block = info["block_id"] as? String, state = info["state"] as? String
        let action = response.actionIdentifier
        await MainActor.run {
            // Still listed, even if marked seen or snoozed since.
            guard let row = lookup(block, in: self.reported, self.crews) else { return }
            switch action {
            // Only what the banner was about: an agent that has moved on isn't snoozed.
            case "snooze": if let row = announced(row, as: state) { self.snooze(row, until: Date() + 3600) }
            case "peek": self.openPeek(row)
            default: self.jump(to: row)
            }
        }
    }

    /// First launch, and Run Setup… in the menu: asks macOS for permission to show banners,
    /// then opens Rex Roar's page in System Settings so you can pick how they look.
    @objc func runSetup() {
        UserDefaults.standard.set(true, forKey: "setUp")
        let remoteOn = rexRemoteControl
        let alert = NSAlert()
        alert.messageText = "Set up Rex Roar"
        alert.informativeText = """
            1. Banners
            Rex Roar shows a banner when an agent is blocked, fails or finishes. macOS asks for permission, then Notifications settings opens so you can choose banners or alerts that stay on screen.

            2. Remote Control in Rex
            To go to an agent in another session, turn it on in Rex:
            Rex → Settings → General → Remote Control → on
            """ + (remoteOn
                ? "\nIt is already on."
                : "\nIt is off now. Rex Settings opens after this" + (AXIsProcessTrusted() ? "." : ": press ⌘, in Rex if it doesn't."))
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                self.banners = true
                self.bannersAllowed = granted
                self.item.menu = self.menu()
                if granted {
                    let content = UNMutableNotificationContent()
                    content.title = "Rex Roar is set up"
                    content.body = "Banners like this appear when an agent needs you."
                    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "setup", content: content, trigger: nil))
                }
                self.openNotificationSettings()
                if !remoteOn { self.openRexSettings() }
            }
        }
    }

    /// Rex's Remote Control setting, read from Rex's own preferences. Going to an agent in
    /// another session needs it.
    var rexRemoteControl: Bool {
        (CFPreferencesCopyAppValue("rex.client.remoteControl" as CFString, rexBundleID as CFString) as? NSNumber)?.boolValue ?? false
    }

    @objc func openRexSettings() {
        guard let rex = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rexBundleID) else { return }
        NSWorkspace.shared.openApplication(at: rex, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            // ⌘, opens Settings. Sending a key needs Accessibility, which Quiet While You
            // Watch asks for; without it, you press it.
            guard AXIsProcessTrusted() else { return }
            DispatchQueue.main.async { self.pressCommandComma(tries: 10) }
        }
    }

    /// Sends ⌘, once Rex is the front app, checking every 0.3 seconds. If it never comes
    /// to the front, nothing is sent: the keys would land in another app.
    func pressCommandComma(tries: Int) {
        guard tries > 0 else { return }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == rexBundleID else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.pressCommandComma(tries: tries - 1) }
            return
        }
        let comma: CGKeyCode = 43
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: comma, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    @objc func remoteControlFromMenu() {
        // Read again: it may have been turned on since the menu was built.
        if rexRemoteControl { return }
        openRexSettings()
    }

    func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Asks macOS whether banners are allowed, so the Banners switch can tell the truth.
    func checkBannerPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            DispatchQueue.main.async {
                guard allowed != self.bannersAllowed else { return }
                self.bannersAllowed = allowed
                self.item.menu = self.menu()
            }
        }
    }

    // MARK: Menu

    /// Times and context sizes move on while the menu is closed, so refill it as it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        checkBannerPermission()
        updater.checkIfDue()
        let fresh = self.menu(detailed: true)
        menu.removeAllItems()
        for entry in fresh.items {
            fresh.removeItem(entry)
            menu.addItem(entry)
        }
    }

    /// `detailed` adds the line under each agent and the usage limits. They read files, so
    /// they are only asked for as the menu opens, not on every status change.
    func menu(detailed: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        let now = Date()
        if findRex() == nil {
            menu.addItem(withTitle: "Can't find the rex command", action: nil, keyEquivalent: "")
        } else if !connected {
            menu.addItem(withTitle: "Not connected to Rex. Retrying…", action: nil, keyEquivalent: "")
        } else {
            // One feed down while another is up: say which, or its agents just vanish.
            for host in [""] + remoteHosts where !primedSources.contains(host) {
                menu.addItem(
                    withTitle: host.isEmpty ? "Not connected to Rex on this Mac. Retrying…" : "Not connected to \(host). Retrying…",
                    action: nil, keyEquivalent: "")
            }
            if rows.isEmpty { menu.addItem(withTitle: "No agents are running", action: nil, keyEquivalent: "") }
        }
        if let until = pausedUntil, until > now {
            let paused = menu.addItem(
                withTitle: "Alerts Paused Until \(until.formatted(date: .omitted, time: .shortened)): Resume",
                action: #selector(resumeAlerts), keyEquivalent: "")
            paused.target = self
        }
        let groups: [(String, (String) -> Bool)] = [
            ("Needs You", needsYou),
            ("Finished", { $0 == "done" }),
            ("Working", { $0 == "working" }),
        ]
        var number = 0
        let panes = quietPanes
        // A lead seen out of `rows` still heads its team as itself. A snoozed one is listed
        // under Snoozed, so its team gets a stand-in.
        let sleeping = Set(snoozed.map(\.paneKey))
        let found = teams(rows, leads: reported.filter { !sleeping.contains($0.paneKey) })
        let team = Dictionary(uniqueKeysWithValues: found.map { ($0.key, $0) })
        func teamOf(_ row: Row) -> Team? { team[row.paneKey] }
        // One agent, then its helpers indented under it.
        func add(_ row: Row, depth: Int) {
            number += 1
            // 1 to 9 pick an agent while the menu is open.
            let key = number <= 9 ? "\(number)" : ""
            let entry = NSMenuItem(title: self.title(row), action: #selector(jump(_:)), keyEquivalent: key)
            entry.keyEquivalentModifierMask = []
            entry.target = self
            entry.representedObject = row.block_id
            entry.indentationLevel = depth
            let crew = teamOf(row)
            if let crew { entry.title += " · \(crew.summary)" }
            // Waiting more than half an hour, blocked and already looked at, or a quiet
            // pane that doesn't count: dimmed, so the fresh ones stand out. A quiet
            // blocked pane still counts, so it isn't dimmed.
            if RexRoarCore.quiet(row, patterns: panes) { entry.title += " · quiet" }
            if RexRoarCore.hushed(row, panes) || isStale(row, now: now, after: 1800) || (row.state != "working" && seen.contains(row.key)) {
                entry.attributedTitle = NSAttributedString(
                    string: entry.title, attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            }
            // Under it: how long, where, and how full its context is. A lead that reports
            // nothing has none of that.
            if detailed, row.state != "idle" {
                let line = details(row, now: now, home: FileManager.default.homeDirectoryForCurrentUser, named: row.title?.isEmpty == false)
                // Before macOS 14.4 a menu item has no second line, so it goes in the tooltip.
                if #available(macOS 14.4, *) { entry.subtitle = line }
                entry.toolTip = [line, row.msg].compactMap { $0 }.joined(separator: "\n")
            }
            menu.addItem(entry)
            // Holding Option turns the line into Snooze 1 Hour.
            if row.state != "working", row.state != "idle" {
                let alt = NSMenuItem(title: "Snooze 1 Hour: \(entry.title)", action: #selector(snoozeFromMenu), keyEquivalent: key)
                alt.target = self
                alt.representedObject = row.block_id
                alt.tag = 1
                alt.isAlternate = true
                alt.keyEquivalentModifierMask = .option
                alt.indentationLevel = depth
                menu.addItem(alt)
            }
            guard let crew else { return }
            for helper in crew.helpers { add(helper, depth: depth + 1) }
            // A task runs in the lead's pane, so clicking it goes there.
            for task in row.tasks ?? [] {
                let word = task.state == "error" ? "failed" : task.state
                let text = ["↳ \(task.title ?? task.id)", word, task.msg].compactMap { $0 }.joined(separator: " · ")
                let line = NSMenuItem(title: text.count > 80 ? text.prefix(79) + "…" : text, action: #selector(jump(_:)), keyEquivalent: "")
                line.target = self
                line.representedObject = row.block_id
                line.indentationLevel = depth + 1
                menu.addItem(line)
            }
        }
        // Helpers go under their lead, and a lead that reports nothing still heads its team.
        let top = heads(rows, found)
        for (title, belongs) in groups {
            let group = top.filter { belongs(teamOf($0)?.state(hushing: panes) ?? $0.state) }
            guard !group.isEmpty else { continue }
            menu.addItem(.sectionHeader(title: title))
            for row in group { add(row, depth: 0) }
        }
        if !snoozed.isEmpty {
            menu.addItem(.sectionHeader(title: "Snoozed"))
            for row in snoozed {
                let entry = NSMenuItem(title: self.title(row), action: #selector(wakeAndJump), keyEquivalent: "")
                entry.target = self
                entry.representedObject = row.block_id
                let line = snoozes[snoozeKey(row)].map { "Until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
                if #available(macOS 14.4, *) { entry.subtitle = line }
                entry.toolTip = "\(line). Click to go to it now."
                menu.addItem(entry)
            }
        }
        if !rows.isEmpty {
            menu.addItem(.separator())
            let peek = menu.addItem(withTitle: "Peek & Reply", action: nil, keyEquivalent: "")
            peek.submenu = NSMenu()
            for row in rows {
                let entry = peek.submenu!.addItem(withTitle: self.title(row), action: #selector(peekFromMenu), keyEquivalent: "")
                entry.target = self
                entry.representedObject = row.block_id
            }
        }
        let snoozable = rows.filter { $0.state != "working" }
        if !snoozable.isEmpty {
            let snooze = menu.addItem(withTitle: "Snooze", action: nil, keyEquivalent: "")
            snooze.submenu = NSMenu()
            for row in snoozable {
                let agent = snooze.submenu!.addItem(withTitle: self.title(row), action: nil, keyEquivalent: "")
                agent.submenu = NSMenu()
                for (index, choice) in Self.snoozeChoices.enumerated() {
                    let entry = agent.submenu!.addItem(withTitle: choice, action: #selector(snoozeFromMenu), keyEquivalent: "")
                    entry.target = self
                    entry.representedObject = row.block_id
                    entry.tag = index
                }
            }
        }
        if !waiting(rows, seen: seen, quiet: quietPanes).isEmpty {
            let clear = menu.addItem(withTitle: "Mark All as Seen", action: #selector(markAllSeen), keyEquivalent: "")
            clear.target = self
        }
        if detailed {
            let usage = usageItems(now: now)
            if !usage.isEmpty {
                menu.addItem(.sectionHeader(title: "Usage"))
                usage.forEach(menu.addItem)
            }
        }
        menu.addItem(.separator())
        let pause = menu.addItem(withTitle: "Pause Alerts", action: nil, keyEquivalent: "")
        pause.submenu = NSMenu()
        for (index, choice) in Self.pauseChoices.enumerated() {
            let entry = pause.submenu!.addItem(withTitle: choice, action: #selector(pauseAlerts), keyEquivalent: "")
            entry.target = self
            entry.tag = index
        }
        if detailed, !rexRemoteControl {
            let remote = menu.addItem(withTitle: "Turn On Remote Control in Rex…", action: #selector(remoteControlFromMenu), keyEquivalent: "")
            remote.target = self
            remote.toolTip = "Needed to go to an agent in another session. Rex → Settings → General → Remote Control."
        }
        updater.items().forEach(menu.addItem)
        let settings = menu.addItem(withTitle: "Settings", action: nil, keyEquivalent: "")
        settings.submenu = settingsMenu(detailed: detailed)
        let test = menu.addItem(withTitle: "Test Roar", action: #selector(testRoar), keyEquivalent: "")
        test.target = self
        let setup = menu.addItem(withTitle: "Run Setup…", action: #selector(runSetup), keyEquivalent: "")
        setup.target = self
        menu.addItem(withTitle: "Quit Rex Roar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    func title(_ row: Row) -> String {
        // The terminal's title is what the agent calls its task.
        let task = row.title.flatMap { $0.isEmpty ? nil : $0 }
        var parts = [row.session ?? "session", task ?? row.app ?? row.label ?? "terminal"]
        if let host = row.host { parts[0] = "\(host): \(parts[0])" }
        if row.state == "error" { parts.append("failed") }
        if let detail = row.msg ?? row.kind { parts.append(detail) }
        let text = parts.joined(separator: " · ")
        return text.count > 80 ? text.prefix(79) + "…" : text
    }

    /// Acts blocked for a few seconds whatever the agents are doing, with the sound and a
    /// sample banner if those are on, to check them by eye.
    @objc func testRoar() {
        testUntil = Date() + 4
        if !muted, let name = sounds.blocked { NSSound(named: name)?.play() }
        if banners {
            let content = UNMutableNotificationContent()
            content.title = "Test · rex-roar needs you"
            content.body = "This is what a blocked agent looks like."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test", content: content, trigger: nil))
        }
    }

    @objc func toggleSound() {
        muted.toggle()
        item.menu = menu()
    }

    /// Turning it on asks macOS for permission, and opens Notifications settings if
    /// macOS says no, since only the user can change that there.
    @objc func toggleBanners() {
        if banners && bannersAllowed {
            banners = false
            item.menu = menu()
            return
        }
        banners = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                self.bannersAllowed = granted
                self.item.menu = self.menu()
                if !granted { self.openNotificationSettings() }
            }
        }
    }

    /// Turning it on asks macOS for Accessibility permission if the app doesn't have it.
    @objc func toggleQuiet() {
        if quietWhileWatching && AXIsProcessTrusted() {
            quietWhileWatching = false
        } else {
            quietWhileWatching = true
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        item.menu = menu()
    }

    @objc func pickSize(_ sender: NSMenuItem) {
        sizeName = Self.sizes[sender.tag].name
        item.menu = menu()
    }

    @objc func toggleAnimate() {
        animates.toggle()
        item.menu = menu()
    }

    @objc func toggleWalk() {
        walks.toggle()
        // Turned on, it heads out after a couple of seconds so you can see it. Turned off
        // while it is out, it runs home.
        if walks { wander = Wander(firstRest: 16) }
        item.menu = menu()
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSSound.beep()
        }
        item.menu = menu()
    }

    static let snoozeChoices = ["15 Minutes", "1 Hour", "Until Tomorrow Morning"]

    func snoozeEnd(_ choice: Int, now: Date = Date()) -> Date {
        switch choice {
        case 0: return now + 15 * 60
        case 1: return now + 3600
        default: return tomorrowMorning(after: now)
        }
    }

    @objc func snoozeFromMenu(_ sender: NSMenuItem) {
        guard let row = lookup(sender.representedObject as? String, in: reported, crews) else { return }
        snooze(row, until: snoozeEnd(sender.tag))
    }

    /// Hides a waiting agent until `until`, or until it moves to another state.
    func snooze(_ row: Row, until: Date) {
        // A working agent isn't waiting on you.
        guard row.state != "working" else { return }
        snoozes[snoozeKey(row)] = until
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [row.block_id])
        refresh()
    }

    @objc func wakeAndJump(_ sender: NSMenuItem) {
        guard let row = snoozed.first(where: { $0.block_id == sender.representedObject as? String }) else { return }
        snoozes[snoozeKey(row)] = nil
        jump(to: row)
    }

    /// Brings snoozed agents back when they are due, with a sound and a banner.
    func scheduleWake(after delay: TimeInterval = 0) {
        wakeTimer?.invalidate()
        wakeTimer = nil
        guard let soonest = snoozes.values.min() else { return }
        let due = max(soonest, Date() + delay)
        let timer = Timer(fire: max(due, Date()) + 0.5, interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            // With no feed there is nothing to wake yet; the snooze stays due until there is.
            self.connected ? self.refresh() : self.scheduleWake(after: 5)
        }
        RunLoop.main.add(timer, forMode: .common)
        wakeTimer = timer
    }

    @objc func markAllSeen() {
        seen.formUnion(reported.map(\.key))
        refresh()
    }

    /// `rexroar://next`, sent by the Roar: Jump to Next Waiting action.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.host == "next" }) else { return }
        if connected { jumpToNext() } else { pendingNext = true }
    }

    func jumpToNext() {
        guard let row = nextWaiting(rows, after: lastJump, quiet: quietPanes) else { return NSSound.beep() }
        lastJump = row.block_id
        jump(to: row)
    }

    @objc func jump(_ sender: NSMenuItem) {
        guard let row = lookup(sender.representedObject as? String, in: reported, crews) else { return }
        jump(to: row)
    }

    func jump(to row: Row) {
        seen.insert(row.key)
        refresh()
        DispatchQueue.global().async {
            rex(["focus", "-s", row.session_id, row.block_id], host: row.host)
            // Showing another session needs Remote Control turned on in Rex. Without it this
            // fails and Rex just comes to the front.
            var select = ["do", "session.select", "session_id=\(row.session_id)"]
            if let window = row.window_id { select.append("window_id=\(window)") }
            if let app = rexAppClient(host: row.host) { select = ["-C", app] + select }
            // Without one Rex app to aim at, select in whichever the server picks.
            rex(select, host: row.host)
            DispatchQueue.main.async {
                NSRunningApplication.runningApplications(withBundleIdentifier: rexBundleID).first?.activate()
            }
        }
    }
}

/// The ID of this Mac's Rex app on `host`'s server, nil for this Mac's. Nil if it can't
/// be told apart from another device's.
func rexAppClient(host: String? = nil) -> String? {
    guard let data = rex(["client", "ls", "--json"], host: host) else { return nil }
    let pid = NSRunningApplication.runningApplications(withBundleIdentifier: rexBundleID).first?.processIdentifier
    return appClient(data, remote: host != nil, rexPid: pid.map(Int.init))
}

/// Rex's own menu bar glyph, read from the installed app. A paw print if Rex isn't installed.
func rexGlyph() -> NSImage {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rexBundleID),
       let glyph = Bundle(url: url)?.image(forResource: "RexieGlyph") { return glyph }
    return NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: nil) ?? NSImage()
}

// `rex do feed.lua --all --for 2s | RexRoar --details` prints the line the menu shows
// under each agent and exits.
if CommandLine.arguments.contains("--details") {
    for row in readLine().flatMap(decodeRows) ?? [] {
        print(details(row, now: Date(), home: FileManager.default.homeDirectoryForCurrentUser, named: true))
    }
    exit(0)
}

// `RexRoar --gifs DIR` writes the README's animations and exits.
if let flag = CommandLine.arguments.firstIndex(of: "--gifs"), CommandLine.arguments.count > flag + 1 {
    try Critter(glyph: rexGlyph()).writeGifs(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

// `RexRoar --icon Out.iconset` writes the app icon at every size macOS wants and exits.
// scripts/build-app.sh turns the folder into AppIcon.icns.
if let flag = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > flag + 1 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for (factor, suffix) in [(1, ""), (2, "@2x")] {
            guard let png = appIcon(side: points * factor)?.representation(using: .png, properties: [:]) else { exit(1) }
            try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
        }
    }
    exit(0)
}

// `RexRoar --filmstrip out.png` writes every animation loop to a picture and exits.
if let flag = CommandLine.arguments.firstIndex(of: "--filmstrip"), CommandLine.arguments.count > flag + 1 {
    let critter = Critter(glyph: rexGlyph())
    for (y, row) in critter.body.enumerated() {
        print(row.map { $0 ? "#" : "." }.joined(), y == critter.jaw ? "< jaw" : "")
    }
    let extra = CommandLine.arguments.dropFirst(flag + 2).compactMap { Int($0) }
    let strip = extra.count == 2 ? critter.filmstrip(frames: extra[0], scale: CGFloat(extra[1])) : critter.filmstrip()
    guard let tiff = strip.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
