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

/// Runs `rex` and returns what it printed, or nil when it failed.
@discardableResult
func rex(_ args: [String]) -> Data? {
    guard let rexURL = findRex() else { return nil }
    let process = Process()
    process.executableURL = rexURL
    process.arguments = ["--autostart=false"] + args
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
    var feed: Process?
    /// Every session's name, agents or not, from the feed.
    var localSessions: [String]?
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

    /// False until the feed's first list arrives. What was already waiting at launch is
    /// not news, so it gets no sound or banner.
    var primed = false
    /// True once the feed has printed a list, false again when it stops. A stopped feed
    /// must not look like "nothing is running".
    var connected = false
    /// Seconds before the feed is started again. Doubles while it keeps failing.
    var retryDelay = 5.0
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
        guard present(idle: idle, locked: session?["CGSSessionScreenIsLocked"] as? Bool ?? false) else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        // Asked every second on the main thread: a hung Rex mustn't hang this app.
        AXUIElementSetMessagingTimeout(app, 0.25)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success,
              let title = title as? String else { return nil }
        // An older feed sends no session names: use the agents' sessions.
        let names = localSessions ?? Array(Set(reported.compactMap(\.session)))
        return sessionOnScreen(title: title, sessions: names)
    }

    var muted: Bool {
        get { UserDefaults.standard.bool(forKey: "muted") }
        set { UserDefaults.standard.set(newValue, forKey: "muted") }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        walker.onClick = { [weak self] in self?.calledHome = true }
        UNUserNotificationCenter.current().delegate = self
        let snooze = UNNotificationAction(identifier: "snooze", title: "Snooze 1 Hour")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "agent", actions: [snooze], intentIdentifiers: [])
        ])
        // Switching sessions inside Rex tells the server nothing, so look at Rex's title
        // once a second. Moving focus within a session comes through the feed.
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.connected, self.rexSessionOnScreen() != self.onScreen else { return }
            self.update(self.reported)
        }
        RunLoop.main.add(watch, forMode: .common)
        checkBannerPermission()
        render(old: [])
        startFeed()
        if !UserDefaults.standard.bool(forKey: "setUp") { runSetup() }
    }

    func applicationWillTerminate(_ note: Notification) {
        feed?.terminationHandler = nil
        feed?.terminate()
    }

    // MARK: Feed

    func startFeed() {
        let script = ProcessInfo.processInfo.environment["REX_ROAR_FEED"]
            ?? Bundle.main.resourceURL?.appendingPathComponent("feed.lua").path
        guard let rexURL = findRex(), let script else { return retryFeed() }
        let process = Process()
        process.executableURL = rexURL
        process.arguments = ["--autostart=false", "do", script, "--all"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        var buffer = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            buffer.append(handle.availableData)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                buffer.removeSubrange(...newline)
                guard let rows = decodeRows(line) else { continue }
                let sessions = decodeSessions(line)
                DispatchQueue.main.async { self?.update(rows, sessions: sessions) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                // What the restarted feed lists first was already waiting: not news.
                self?.update([], live: false)
                self?.retryFeed()
            }
        }
        guard (try? process.run()) != nil else { return retryFeed() }
        feed = process
    }

    /// The server may not be running yet, or may have restarted.
    func retryFeed() {
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) { [weak self] in self?.startFeed() }
        retryDelay = min(retryDelay * 2, 60)
    }

    /// `live` is false when the feed has stopped and the list is only being emptied.
    func update(_ new: [Row], sessions: [String]? = nil, live: Bool = true) {
        let old = rows
        reported = new
        if let sessions { localSessions = sessions }
        if !live { localSessions = nil }
        let now = Date()
        // What you are looking at in Rex is seen as it happens.
        onScreen = rexSessionOnScreen()
        looking = Set(watched(new, session: onScreen).map(\.key))
        let kept = pruned(seen, rows: new).union(looking)
        if kept != seen { seen = kept }
        // A snooze that ran out is news, even in the feed's first list after a reconnect.
        let woke = Set(snoozes.filter { $0.value <= now }.map(\.key))
        let left = liveSnoozes(snoozes, rows: new, now: now)
        if left != snoozes { snoozes = left }
        let shown = unseen(new, seen: seen)
        rows = awake(shown, snoozes: snoozes, now: now)
        snoozed = asleep(shown, snoozes: snoozes, now: now)
        scheduleWake()
        connected = live
        if live { retryDelay = 5 }
        render(old: old, woke: woke)
        primed = live
        if live, pendingNext {
            pendingNext = false
            jumpToNext()
        }
    }

    // MARK: Drawing

    func render(old: [Row], woke: Set<String> = []) {
        guard let button = item.button else { return }
        let now = summarize(rows)
        mood = now.mood
        button.title = now.count > 0 ? " \(now.count)" : ""
        button.setAccessibilityLabel("Rex Roar: \(now.count) waiting")
        item.menu = menu()

        // A snoozed row that wakes up is news again. One you are looking at is not.
        let latest = news(old: old, new: rows).filter { !looking.contains($0.key) }
        let fresh = primed ? latest : latest.filter { woke.contains(snoozeKey($0)) }
        if fresh.contains(where: \.needsYou), !muted { NSSound(named: "Funk")?.play() }
        if banners { fresh.forEach(notify) }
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
    func notify(_ row: Row) {
        let content = UNMutableNotificationContent()
        let who = [row.session, row.app].compactMap { $0 }.joined(separator: " · ")
        content.title = row.state == "done" ? "\(who) finished" : row.state == "error" ? "\(who) failed" : "\(who) needs you"
        content.body = row.msg ?? ""
        content.userInfo = ["block_id": row.block_id, "state": row.state]
        content.categoryIdentifier = "agent"
        // One banner per terminal: a newer one replaces the last.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: row.block_id, content: content, trigger: nil))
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
            guard let row = self.reported.first(where: { $0.block_id == block }) else { return }
            if action == "snooze" {
                // Only what the banner was about: an agent that has moved on isn't snoozed.
                if row.state == state { self.snooze(row, until: Date() + 3600) }
            } else {
                self.jump(to: row)
            }
        }
    }

    /// First launch, and Run Setup… in the menu: asks macOS for permission to show banners,
    /// then opens Rex Roar's page in System Settings so you can pick how they look.
    @objc func runSetup() {
        UserDefaults.standard.set(true, forKey: "setUp")
        let alert = NSAlert()
        alert.messageText = "Set up Rex Roar"
        alert.informativeText = "Rex Roar can show a banner when an agent is blocked, fails or finishes. macOS will ask for permission, then Notifications settings opens so you can choose banners or alerts that stay on screen."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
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
            }
        }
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
        let fresh = self.menu(detailed: true)
        menu.removeAllItems()
        for entry in fresh.items {
            fresh.removeItem(entry)
            menu.addItem(entry)
        }
    }

    /// `detailed` adds the line under each agent. It reads files, so it is only asked for
    /// as the menu opens, not on every status change.
    func menu(detailed: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        if findRex() == nil {
            menu.addItem(withTitle: "Can't find the rex command", action: nil, keyEquivalent: "")
        } else if !connected {
            menu.addItem(withTitle: "Not connected to Rex. Retrying…", action: nil, keyEquivalent: "")
        } else if rows.isEmpty {
            menu.addItem(withTitle: "No agents are running", action: nil, keyEquivalent: "")
        }
        let groups: [(String, (Row) -> Bool)] = [
            ("Needs You", { $0.needsYou }),
            ("Finished", { $0.state == "done" }),
            ("Working", { $0.state == "working" }),
        ]
        for (title, belongs) in groups {
            let group = rows.filter(belongs)
            guard !group.isEmpty else { continue }
            menu.addItem(.sectionHeader(title: title))
            for row in group {
                let entry = NSMenuItem(title: self.title(row), action: #selector(jump(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = row.block_id
                // Under it: how long, where, and how full its context is.
                if detailed {
                    let line = details(row, now: Date(), home: FileManager.default.homeDirectoryForCurrentUser, named: row.title?.isEmpty == false)
                    // Before macOS 14.4 a menu item has no second line, so it goes in the tooltip.
                    if #available(macOS 14.4, *) { entry.subtitle = line }
                    entry.toolTip = [line, row.msg].compactMap { $0 }.joined(separator: "\n")
                }
                menu.addItem(entry)
                // Holding Option turns the line into Snooze 1 Hour.
                if row.state != "working" {
                    let alt = NSMenuItem(title: "Snooze 1 Hour: \(entry.title)", action: #selector(snoozeFromMenu), keyEquivalent: "")
                    alt.target = self
                    alt.representedObject = row.block_id
                    alt.tag = 1
                    alt.isAlternate = true
                    alt.keyEquivalentModifierMask = .option
                    menu.addItem(alt)
                }
            }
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
        let snoozable = rows.filter { $0.state != "working" }
        if !snoozable.isEmpty {
            menu.addItem(.separator())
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
        if rows.contains(where: { $0.state == "done" || $0.state == "error" }) {
            menu.addItem(.separator())
            let clear = menu.addItem(withTitle: "Mark All as Seen", action: #selector(markAllSeen), keyEquivalent: "")
            clear.target = self
        }
        menu.addItem(.separator())
        let test = menu.addItem(withTitle: "Test Roar", action: #selector(testRoar), keyEquivalent: "")
        test.target = self
        let sound = menu.addItem(withTitle: "Sound", action: #selector(toggleSound), keyEquivalent: "")
        sound.target = self
        sound.state = muted ? .off : .on
        let banner = menu.addItem(withTitle: "Banners", action: #selector(toggleBanners), keyEquivalent: "")
        banner.target = self
        banner.state = banners && bannersAllowed ? .on : .off
        let quiet = menu.addItem(withTitle: "Quiet While You Watch", action: #selector(toggleQuiet), keyEquivalent: "")
        quiet.target = self
        quiet.state = quietWhileWatching && AXIsProcessTrusted() ? .on : .off
        quiet.toolTip = "No sound or banner for the pane you are looking at in Rex, and it clears from the count. Needs Accessibility permission to read which session Rex shows."
        let sizeItem = menu.addItem(withTitle: "Size", action: nil, keyEquivalent: "")
        sizeItem.submenu = NSMenu()
        for (index, choice) in Self.sizes.enumerated() {
            let entry = sizeItem.submenu!.addItem(withTitle: choice.name, action: #selector(pickSize), keyEquivalent: "")
            entry.target = self
            entry.tag = index
            entry.state = choice.name == sizeName ? .on : .off
        }
        let animate = menu.addItem(withTitle: "Animate", action: #selector(toggleAnimate), keyEquivalent: "")
        animate.target = self
        animate.state = animates ? .on : .off
        let walk = menu.addItem(withTitle: "Hunt When Idle", action: #selector(toggleWalk), keyEquivalent: "")
        walk.target = self
        walk.state = walks && animates ? .on : .off
        if !animates { walk.action = nil }
        walk.toolTip = "When no agent needs you, Rex grows legs and hunts small creatures along the menu bar"
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let setup = menu.addItem(withTitle: "Run Setup…", action: #selector(runSetup), keyEquivalent: "")
        setup.target = self
        menu.addItem(withTitle: "Quit Rex Roar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    func title(_ row: Row) -> String {
        // The terminal's title is what the agent calls its task.
        let task = row.title.flatMap { $0.isEmpty ? nil : $0 }
        var parts = [row.session ?? "session", task ?? row.app ?? row.label ?? "terminal"]
        if row.state == "error" { parts.append("failed") }
        if let detail = row.msg ?? row.kind { parts.append(detail) }
        let text = parts.joined(separator: " · ")
        return text.count > 80 ? text.prefix(79) + "…" : text
    }

    /// Acts blocked for a few seconds whatever the agents are doing, with the sound and a
    /// sample banner if those are on, to check them by eye.
    @objc func testRoar() {
        testUntil = Date() + 4
        if !muted { NSSound(named: "Funk")?.play() }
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
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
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
        guard let row = rows.first(where: { $0.block_id == sender.representedObject as? String }) else { return }
        snooze(row, until: snoozeEnd(sender.tag))
    }

    /// Hides a waiting agent until `until`, or until it moves to another state.
    func snooze(_ row: Row, until: Date) {
        // A working agent isn't waiting on you.
        guard row.state != "working" else { return }
        snoozes[snoozeKey(row)] = until
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [row.block_id])
        update(reported)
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
            self.connected ? self.update(self.reported) : self.scheduleWake(after: 5)
        }
        RunLoop.main.add(timer, forMode: .common)
        wakeTimer = timer
    }

    @objc func markAllSeen() {
        seen.formUnion(reported.map(\.key))
        update(reported)
    }

    /// `rexroar://next`, sent by the Roar: Jump to Next Waiting action.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.host == "next" }) else { return }
        if connected { jumpToNext() } else { pendingNext = true }
    }

    func jumpToNext() {
        guard let row = nextWaiting(rows, after: lastJump) else { return NSSound.beep() }
        lastJump = row.block_id
        jump(to: row)
    }

    @objc func jump(_ sender: NSMenuItem) {
        guard let row = rows.first(where: { $0.block_id == sender.representedObject as? String }) else { return }
        jump(to: row)
    }

    func jump(to row: Row) {
        seen.insert(row.key)
        update(reported)
        DispatchQueue.global().async {
            rex(["focus", "-s", row.session_id, row.block_id])
            // Showing another session needs Remote Control turned on in Rex. Without it this
            // fails and Rex just comes to the front.
            var select = ["do", "session.select", "session_id=\(row.session_id)"]
            if let window = row.window_id { select.append("window_id=\(window)") }
            if let app = rexAppClient() { select = ["-C", app] + select }
            rex(select)
            DispatchQueue.main.async {
                NSRunningApplication.runningApplications(withBundleIdentifier: rexBundleID).first?.activate()
            }
        }
    }
}

/// The ID of the Rex app connected to the local server.
func rexAppClient() -> String? {
    struct Clients: Decodable {
        struct Client: Decodable {
            struct Info: Decodable { var kind: String? }
            var client_id: String
            var info: Info?
        }
        var clients: [Client]
    }
    guard let data = rex(["client", "ls", "--json"]),
          let list = try? JSONDecoder().decode(Clients.self, from: data) else { return nil }
    return list.clients.first { $0.info?.kind == "app" }?.client_id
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
    // Rex's full-colour logo, for the icon's colours. Without it the icon falls back to pink.
    let rexApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rexBundleID)
    let critter = Critter(glyph: rexGlyph(), colors: rexApp.flatMap { Bundle(url: $0)?.image(forResource: "Rexie") })
    for points in [16, 32, 128, 256, 512] {
        for (factor, suffix) in [(1, ""), (2, "@2x")] {
            guard let png = critter.appIcon(side: points * factor)?.representation(using: .png, properties: [:]) else { exit(1) }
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
