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
    /// install.sh: the app in ~/Applications and the plugin cloned beside init.lua.
    case script(plugin: URL)
    /// A local build or something else: only link the release page.
    case other
}

/// `configDir` is the folder of the Rex `init.lua`. `isClone` says whether a folder is a git clone.
public func installKind(app: URL, home: URL, configDir: URL?, isClone: (URL) -> Bool) -> InstallKind {
    let path = app.standardizedFileURL.path
    if path.hasPrefix("/nix/store/") || path.hasPrefix("/Applications/Nix Apps/")
        || path.hasPrefix(home.appendingPathComponent("Applications/Home Manager Apps").path + "/") {
        return .nix
    }
    guard path == home.appendingPathComponent("Applications/Rex Roar.app").path, let configDir else { return .other }
    let plugin = configDir.appendingPathComponent("rex-roar")
    return isClone(plugin) ? .script(plugin: plugin) : .other
}

// MARK: Running tools

public enum UpdateError: Error, Equatable {
    case failed(String)
    case badSignature, wrongVersion, notSignedByUs, notNotarized
    case notRexRoar, localChanges
}

/// Runs a program with arguments (no shell) and returns what it printed to stdout and
/// stderr. Throws when it exits non-zero.
@discardableResult
public func run(_ tool: URL, _ args: [String]) throws -> String {
    let process = Process()
    process.executableURL = tool
    process.arguments = args
    let out = Pipe()
    process.standardOutput = out
    process.standardError = out
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard process.terminationStatus == 0 else { throw UpdateError.failed("\(tool.lastPathComponent): \(text)") }
    return text
}

@discardableResult
public func runGit(_ args: [String]) throws -> String {
    try run(URL(fileURLWithPath: "/usr/bin/git"), args)
}

// MARK: Checking the download

public let teamID = "3EG86HNY22"
public let bundleID = "com.sudovinh.rex-roar"

/// True when `codesign -dv` output names our bundle ID and team exactly.
public func signedByUs(_ codesignInfo: String) -> Bool {
    let lines = Set(codesignInfo.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
    return lines.contains("Identifier=\(bundleID)") && lines.contains("TeamIdentifier=\(teamID)")
}

/// Refuses the app unless its signature holds, it is the version asked for, it is signed
/// by our team with our bundle ID, and Gatekeeper accepts it.
public func verifyApp(_ app: URL, version: Version) throws {
    let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
    do { try run(codesign, ["--verify", "--strict", app.path]) } catch { throw UpdateError.badSignature }
    let plist = app.appendingPathComponent("Contents/Info.plist")
    guard let info = NSDictionary(contentsOf: plist),
          info["CFBundleShortVersionString"] as? String == version.description else { throw UpdateError.wrongVersion }
    guard let details = try? run(codesign, ["-dv", "--verbose=2", app.path]), signedByUs(details) else {
        throw UpdateError.notSignedByUs
    }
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

/// Moves the plugin clone to tag `vX.Y.Z`, as install.sh does: a detached clone checks out
/// the tag, and one on a branch keeps following it. Returns the old HEAD, for
/// `restorePlugin`. Refuses a clone of something else or with local changes.
public func updatePlugin(at dir: URL, to version: Version, originOK: (String) -> Bool = rexRoarOrigin) throws -> String {
    let git = { (args: [String]) -> String in try runGit(["-C", dir.path] + args) }
    let origin = (try? git(["remote", "get-url", "origin"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard originOK(origin) else { throw UpdateError.notRexRoar }
    guard try git(["status", "--porcelain"]).isEmpty else { throw UpdateError.localChanges }
    let old = try git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    _ = try git(["fetch", "--quiet", "--tags", "origin"])
    if (try? git(["symbolic-ref", "-q", "HEAD"])) != nil {
        _ = try git(["pull", "--quiet", "--ff-only"])
    } else {
        _ = try git(["-c", "advice.detachedHead=false", "checkout", "--quiet", "refs/tags/v\(version)"])
    }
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
