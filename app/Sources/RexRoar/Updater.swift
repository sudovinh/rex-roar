import AppKit
import RexRoarCore

/// Checks GitHub for a newer release at most once a day and offers it in the menu.
/// How it updates depends on how the app was installed: see `InstallKind`.
final class Updater: NSObject {
    let defaults = UserDefaults.standard
    let running = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    var kind: InstallKind = .other
    var busy = false
    /// When the install kind was last worked out, and when GitHub was last asked.
    var detectedAt: Date?
    var askedAt: Date?

    /// The newest release seen, kept across restarts.
    var latest: Version? {
        get { defaults.string(forKey: "updateLatest").flatMap(Version.init) }
        set { defaults.set(newValue?.description, forKey: "updateLatest") }
    }

    var checkedAt: Date? {
        get { defaults.object(forKey: "updateCheckedAt") as? Date }
        set { defaults.set(newValue, forKey: "updateCheckedAt") }
    }

    /// Set just before an update relaunches the app, so the new one offers to reload Rex.
    /// After a day it is assumed Rex was reloaded some other way.
    var reloadPending: Bool {
        get {
            guard let since = defaults.object(forKey: "updateReloadPendingSince") as? Date else { return false }
            return abs(Date().timeIntervalSince(since)) < 86_400
        }
        set { defaults.set(newValue ? Date() : nil, forKey: "updateReloadPendingSince") }
    }

    var available: Version? { newerVersion(latest: latest, running: running) }

    func start() {
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        RunLoop.main.add(timer, forMode: .common)
        checkIfDue()
    }

    /// Works out how the app was installed. Done again later, at most once a minute, while
    /// it isn't Nix: Rex may not have answered yet at login.
    func detectKind() {
        if case .nix = kind { return }
        if let detectedAt, Date().timeIntervalSince(detectedAt) < 60 { return }
        detectedAt = Date()
        DispatchQueue.global().async {
            let app = Bundle.main.bundleURL
            let kind = installKind(
                app: app, home: FileManager.default.homeDirectoryForCurrentUser,
                configDir: rexConfigDir(), signedRelease: signedRelease(app), isReleaseClone: detachedClone)
            DispatchQueue.main.async { if !self.busy { self.kind = kind } }
        }
    }

    /// Asks GitHub for the latest release if the last answer is over a day old. A failed
    /// ask is tried again after an hour, not on every menu open.
    func checkIfDue() {
        detectKind()
        guard checkDue(last: checkedAt, now: Date()) else { return }
        if let askedAt, Date().timeIntervalSince(askedAt) < 3600 { return }
        ask(then: nil)
    }

    /// `then` gets whether GitHub answered.
    func ask(then done: ((Bool) -> Void)?) {
        askedAt = Date()
        var request = URLRequest(url: releasesAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("rex-roar", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let version = (response as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap(latestRelease) : nil
            DispatchQueue.main.async {
                if let version {
                    self?.latest = version
                    self?.checkedAt = Date()
                }
                done?(version != nil)
            }
        }.resume()
    }

    /// Settings → Check for Updates.
    func checkNowItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates", action: #selector(checkNow), keyEquivalent: "")
        item.target = self
        item.toolTip = "Rex Roar also checks GitHub once a day."
        return item
    }

    @objc func checkNow() {
        ask { [weak self] answered in
            guard let self else { return }
            let alert = NSAlert()
            if !answered {
                alert.messageText = "Couldn't reach GitHub"
                alert.informativeText = "Check your connection and try again."
            } else if let version = self.available {
                alert.messageText = "Rex Roar \(version) is available"
                alert.informativeText = "Pick it from the Rex Roar menu."
            } else {
                alert.messageText = "Rex Roar is up to date"
                alert.informativeText = "\(self.running ?? "This") is the newest version."
            }
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    /// The menu items: an update, if there is one, and Reload Rex Config after an update.
    func items() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if reloadPending {
            let reload = NSMenuItem(title: "Reload Rex Config", action: #selector(reloadRex), keyEquivalent: "")
            reload.target = self
            reload.toolTip = "Rex Roar was updated. Reload Rex's config to load the new plugin."
            items.append(reload)
        }
        guard let version = available else { return items }
        let item: NSMenuItem
        switch kind {
        case _ where busy:
            item = NSMenuItem(title: "Updating to \(version)…", action: nil, keyEquivalent: "")
        case .nix:
            item = NSMenuItem(title: "Update Available: \(version) (Nix)", action: #selector(openReleasePage), keyEquivalent: "")
            item.toolTip = "Nix installed this app, so update it with Nix. Click to see the release."
        case .script:
            item = NSMenuItem(title: "Update to \(version)…", action: #selector(update), keyEquivalent: "")
            item.toolTip = "Downloads the signed release, updates the plugin and restarts Rex Roar."
        case .other:
            item = NSMenuItem(title: "Update Available: \(version)…", action: #selector(openReleasePage), keyEquivalent: "")
            item.toolTip = "Opens the release page."
        }
        item.target = self
        items.append(item)
        return items
    }

    @objc func openReleasePage() {
        guard let version = available else { return }
        NSWorkspace.shared.open(releasePage(version))
    }

    /// The item stays until the reload works.
    @objc func reloadRex() {
        DispatchQueue.global().async {
            let reloaded = rex(["config", "reload"]) != nil
            DispatchQueue.main.async {
                guard !reloaded else { return self.reloadPending = false }
                let alert = NSAlert()
                alert.messageText = "Couldn't reload Rex's config"
                alert.informativeText = "Is Rex running? Try again, or run `rex config reload`."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    @objc func update() {
        guard case let .script(plugin) = kind, let version = available, !busy else { return }
        busy = true
        let app = Bundle.main.bundleURL
        Task.detached {
            do {
                try await Self.install(version, app: app, plugin: plugin)
                await MainActor.run { self.relaunch(app) }
            } catch {
                await MainActor.run {
                    self.busy = false
                    self.fail(version, error)
                }
            }
        }
    }

    /// Downloads and checks the release, moves the plugin clone to the commit the app was
    /// built from, checks Rex loads it, then swaps the app in. Any failure leaves the old
    /// app, and the plugin where it was.
    static func install(_ version: Version, app: URL, plugin: URL) async throws {
        let fm = FileManager.default
        // On the app's own volume, so the swap is a rename.
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: work) }
        let (download, response) = try await URLSession.shared.download(from: releaseZip(version))
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
            throw UpdateError.failed("The download failed.")
        }
        let zip = work.appendingPathComponent("RexRoar.zip")
        try fm.moveItem(at: download, to: zip)
        let unzipped = work.appendingPathComponent("unzipped")
        try run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zip.path, unzipped.path])
        let new = unzipped.appendingPathComponent("Rex Roar.app")
        try verifyApp(new, version: version)
        guard let commit = appCommit(new) else { throw UpdateError.wrongCommit }
        let old = try updatePlugin(at: plugin, to: version, commit: commit)
        do {
            // As install.sh does: the setup block's pcall hides a plugin that fails to load.
            guard let config = rex(["config", "check", "--json"]), configLoadsPlugin(config) else {
                throw UpdateError.pluginDidNotLoad
            }
            try swapApp(at: app, with: new)
        } catch {
            do { try restorePlugin(at: plugin, head: old) } catch { throw UpdateError.pluginNotRestored(old) }
            throw error
        }
    }

    /// Starts the new app once this one has quit.
    func relaunch(_ app: URL) {
        reloadPending = true
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The pid and path go in as arguments, never into the script's text.
        process.arguments = [
            "-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open "$2""#,
            "sh", String(ProcessInfo.processInfo.processIdentifier), app.path,
        ]
        try? process.run()
        NSApp.terminate(nil)
    }

    func fail(_ version: Version, _ error: Error) {
        let reason: String
        switch error {
        case UpdateError.badSignature, UpdateError.notSignedByUs, UpdateError.notNotarized, UpdateError.wrongVersion:
            reason = "The download isn't the signed Rex Roar \(version), so it wasn't installed."
        case UpdateError.localChanges:
            reason = "The plugin folder has local changes. Commit or discard them, then try again."
        case UpdateError.notRexRoar:
            reason = "The plugin folder isn't a clone of rex-roar."
        case UpdateError.onBranch:
            reason = "The plugin folder follows a branch, so update it with git."
        case UpdateError.wrongCommit:
            reason = "The release's tag doesn't match the commit its app was built from."
        case UpdateError.pluginDidNotLoad:
            reason = "Rex couldn't load the new plugin (rex config check)."
        case let UpdateError.failed(text):
            reason = text
        default:
            reason = error.localizedDescription
        }
        let alert = NSAlert()
        alert.messageText = "Couldn't update to \(version)"
        if case let UpdateError.pluginNotRestored(head) = error {
            let folder: String
            if case let .script(plugin) = kind { folder = plugin.path } else { folder = "the plugin folder" }
            alert.informativeText = "The app wasn't changed, but the plugin couldn't be put back. "
                + "Run `git -C \"\(folder)\" checkout \(head)` to undo it."
        } else {
            alert.informativeText = reason + " Nothing was changed."
        }
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Release Page")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(releasePage(version)) }
    }
}

/// The folder of the init.lua Rex reads, as `rex config check` reports it.
func rexConfigDir() -> URL? {
    guard let data = rex(["config", "check"]) else { return nil }
    let path = String(decoding: data, as: UTF8.self).split(separator: "\n")
        .first { $0.hasPrefix("path: ") }.map { String($0.dropFirst(6)) }
    return path.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
}
