import Foundation

/// A release number, `X.Y.Z`. Nothing else is accepted, so a version from the network is
/// safe to put in a path, a URL or a git argument.
public struct Version: Comparable, CustomStringConvertible {
    public var major, minor, patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        (self.major, self.minor, self.patch) = (major, minor, patch)
    }

    /// `1.2.3` or `v1.2.3`; nil for anything else.
    public init?(_ text: String) {
        let plain = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = plain.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: Version, b: Version) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

public let releasesAPI = URL(string: "https://api.github.com/repos/sudovinh/rex-roar/releases/latest")!

public func releasePage(_ v: Version) -> URL {
    URL(string: "https://github.com/sudovinh/rex-roar/releases/tag/v\(v)")!
}

/// Built from the version, not taken from the API's answer.
public func releaseZip(_ v: Version) -> URL {
    URL(string: "https://github.com/sudovinh/rex-roar/releases/download/v\(v)/RexRoar-\(v).zip")!
}

/// The version of GitHub's `releases/latest` answer, or nil for a draft, a pre-release or junk.
public func latestRelease(_ data: Data) -> Version? {
    guard let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          release["draft"] as? Bool != true, release["prerelease"] as? Bool != true,
          let tag = release["tag_name"] as? String, tag.hasPrefix("v") else { return nil }
    return Version(tag)
}

/// `latest` if it is newer than the running app's version.
public func newerVersion(latest: Version?, running: String?) -> Version? {
    guard let latest, let running = running.flatMap(Version.init), running < latest else { return nil }
    return latest
}

/// True when the last check was more than a day ago, or never, or in the future.
public func checkDue(last: Date?, now: Date) -> Bool {
    guard let last else { return true }
    return abs(now.timeIntervalSince(last)) > 86_400
}

// MARK: How it was installed

public enum InstallKind: Equatable {
    /// Nix owns the app's files; it updates them.
    case nix
    /// install.sh: our signed release in ~/Applications, and the plugin cloned beside
    /// init.lua, detached at a release.
    case script(plugin: URL)
    /// A local build or something else: only link the release page.
    case other
}

/// `configDir` is the folder of the Rex `init.lua`. `signedRelease` says whether the
/// running app is our signed release, not a local build. `isReleaseClone` says whether a
/// folder is a git clone detached at a commit, as install.sh leaves it; one on a branch is
/// someone's working copy.
public func installKind(app: URL, home: URL, configDir: URL?, signedRelease: Bool, isReleaseClone: (URL) -> Bool) -> InstallKind {
    let path = app.standardizedFileURL.path
    if path.hasPrefix("/nix/store/") || path.hasPrefix("/Applications/Nix Apps/")
        || path.hasPrefix(home.appendingPathComponent("Applications/Home Manager Apps").path + "/") {
        return .nix
    }
    guard signedRelease, path == home.appendingPathComponent("Applications/Rex Roar.app").path, let configDir else { return .other }
    let plugin = configDir.appendingPathComponent("rex-roar")
    return isReleaseClone(plugin) ? .script(plugin: plugin) : .other
}

// MARK: Running tools

public enum UpdateError: Error, Equatable {
    case failed(String)
    case badSignature, wrongVersion, notSignedByUs, notNotarized
    case notRexRoar, localChanges, onBranch, wrongCommit, pluginDidNotLoad
    /// The update failed and the plugin clone couldn't be put back at this commit.
    case pluginNotRestored(String)
}

/// Runs a program with arguments (no shell) and returns what it printed to stdout and
/// stderr. `environment` is added to the app's own. Throws when it exits non-zero, or is
/// stopped after `timeout` seconds.
@discardableResult
public func run(_ tool: URL, _ args: [String], environment: [String: String] = [:], timeout: TimeInterval = 120) throws -> String {
    let process = Process()
    process.executableURL = tool
    process.arguments = args
    if !environment.isEmpty {
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    }
    let out = Pipe()
    process.standardOutput = out
    process.standardError = out
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    stop.cancel()
    let text = String(decoding: data, as: UTF8.self)
    if process.terminationReason == .uncaughtSignal {
        throw UpdateError.failed("\(tool.lastPathComponent) stopped after \(Int(timeout)) seconds")
    }
    guard process.terminationStatus == 0 else { throw UpdateError.failed("\(tool.lastPathComponent): \(text)") }
    return text
}

/// The app has no terminal: git and ssh fail rather than wait for a password or host key.
public let gitEnvironment = ["GIT_TERMINAL_PROMPT": "0", "GIT_SSH_COMMAND": "ssh -o BatchMode=yes"]

@discardableResult
public func runGit(_ args: [String]) throws -> String {
    try run(URL(fileURLWithPath: "/usr/bin/git"), args, environment: gitEnvironment)
}

// MARK: Checking the download

/// A Developer ID Application certificate issued by Apple to team 3EG86HNY22, for bundle
/// ID com.sudovinh.rex-roar. install.sh checks the same one; spec/install_test.sh compares.
public let releaseRequirement = #"anchor apple generic and identifier "com.sudovinh.rex-roar" and certificate leaf[subject.OU] = "3EG86HNY22" and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]"#

let codesign = URL(fileURLWithPath: "/usr/bin/codesign")

/// True when the app is our signed release, not a local build.
public func signedRelease(_ app: URL) -> Bool {
    (try? run(codesign, ["--verify", "--strict", "-R=\(releaseRequirement)", app.path])) != nil
}

/// The commit the app was built from, which build-app.sh stamps into Info.plist.
public func appCommit(_ app: URL) -> String? {
    guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
          let commit = info["RexRoarCommit"] as? String,
          commit.count == 40, commit.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdef").contains($0) })
    else { return nil }
    return commit
}

/// Refuses the app unless its signature holds, it is the version asked for, it is signed
/// by our Developer ID with our bundle ID, and Gatekeeper accepts it.
public func verifyApp(_ app: URL, version: Version) throws {
    do { try run(codesign, ["--verify", "--strict", app.path]) } catch { throw UpdateError.badSignature }
    let plist = app.appendingPathComponent("Contents/Info.plist")
    guard let info = NSDictionary(contentsOf: plist),
          info["CFBundleShortVersionString"] as? String == version.description else { throw UpdateError.wrongVersion }
    guard signedRelease(app) else { throw UpdateError.notSignedByUs }
    do { try run(URL(fileURLWithPath: "/usr/sbin/spctl"), ["--assess", "--type", "execute", app.path]) } catch {
        throw UpdateError.notNotarized
    }
}

// MARK: Updating the plugin clone

/// The same remotes install.sh accepts.
public func rexRoarOrigin(_ url: String) -> Bool {
    let url = url.hasSuffix(".git") ? String(url.dropLast(4)) : url
    return url.hasSuffix("github.com/sudovinh/rex-roar") || url.hasSuffix("github.com:sudovinh/rex-roar")
}

/// True when the folder is a git clone detached at a commit, as install.sh leaves it.
public func detachedClone(_ dir: URL) -> Bool {
    guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) else { return false }
    return (try? runGit(["-C", dir.path, "symbolic-ref", "-q", "HEAD"])) == nil
}

/// The `rex config check --json` output lists the plugin's actions.
public func configLoadsPlugin(_ json: Data) -> Bool {
    guard let config = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          let actions = config["actions"] as? [[String: Any]] else { return false }
    return actions.contains { $0["name"] as? String == "roar_start" }
}

/// Moves the detached plugin clone to tag `vX.Y.Z`, but only if the tag names `commit`,
/// the one the signed app was built from. Returns the old HEAD, for `restorePlugin`.
/// Refuses a clone of something else, with local changes, or on a branch.
public func updatePlugin(at dir: URL, to version: Version, commit: String, originOK: (String) -> Bool = rexRoarOrigin) throws -> String {
    let git = { (args: [String]) -> String in try runGit(["-C", dir.path] + args) }
    let origin = (try? git(["remote", "get-url", "origin"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard originOK(origin) else { throw UpdateError.notRexRoar }
    guard try git(["status", "--porcelain"]).isEmpty else { throw UpdateError.localChanges }
    guard (try? git(["symbolic-ref", "-q", "HEAD"])) == nil else { throw UpdateError.onBranch }
    let old = try git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    _ = try git(["fetch", "--quiet", "--tags", "origin"])
    let tagged = try git(["rev-parse", "refs/tags/v\(version)^{commit}"]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard tagged == commit else { throw UpdateError.wrongCommit }
    _ = try git(["-c", "advice.detachedHead=false", "checkout", "--quiet", commit])
    return old
}

/// Puts the clone back where `updatePlugin` found it.
public func restorePlugin(at dir: URL, head: String) throws {
    try runGit(["-C", dir.path, "reset", "--quiet", "--hard", head])
}

// MARK: Swapping the app

/// Replaces the app at `old` with the one at `new` in one step, so a failure leaves the
/// old one in place.
public func swapApp(at old: URL, with new: URL) throws {
    _ = try FileManager.default.replaceItemAt(old, withItemAt: new)
}
