import XCTest
@testable import RexRoarCore

final class UpdateTests: XCTestCase {
    func testParsesOnlyPlainVersions() {
        XCTAssertEqual(Version("0.2.5"), Version(major: 0, minor: 2, patch: 5))
        XCTAssertEqual(Version("v10.0.12"), Version(major: 10, minor: 0, patch: 12))
        for junk in ["", "1.2", "1.2.3.4", "1.2.3-rc1", "v1.2.3 ", "1.2.3\n", "1.2.3;rm", "-1.2.3", "a.b.c", "vv1.2.3", "１.2.3"] {
            XCTAssertNil(Version(junk), junk)
        }
    }

    func testComparesVersionsByNumber() {
        XCTAssertLessThan(Version("0.2.5")!, Version("0.2.10")!)
        XCTAssertLessThan(Version("0.9.9")!, Version("1.0.0")!)
        XCTAssertFalse(Version("1.0.0")! < Version("1.0.0")!)
        XCTAssertEqual(Version("1.2.3")!.description, "1.2.3")
    }

    func testReadsTheLatestRelease() {
        let json = #"{"tag_name":"v0.3.0","html_url":"https://github.com/sudovinh/rex-roar/releases/tag/v0.3.0","draft":false,"prerelease":false}"#
        XCTAssertEqual(latestRelease(Data(json.utf8)), Version("0.3.0"))
    }

    func testIgnoresABadRelease() {
        for json in [
            #"{"tag_name":"v0.3.0-rc1"}"#,
            #"{"tag_name":"v0.3.0","draft":true}"#,
            #"{"tag_name":"v0.3.0","prerelease":true}"#,
            #"{"tag_name":"0.3.0; rm -rf /"}"#,
            #"{"message":"API rate limit exceeded"}"#,
            "not json",
        ] {
            XCTAssertNil(latestRelease(Data(json.utf8)), json)
        }
    }

    func testOffersOnlyANewerVersion() {
        XCTAssertEqual(newerVersion(latest: Version("0.3.0"), running: "0.2.5"), Version("0.3.0"))
        XCTAssertNil(newerVersion(latest: Version("0.2.5"), running: "0.2.5"))
        XCTAssertNil(newerVersion(latest: Version("0.2.4"), running: "0.2.5"))
        XCTAssertNil(newerVersion(latest: nil, running: "0.2.5"))
        // A build without a version can't be compared.
        XCTAssertNil(newerVersion(latest: Version("0.3.0"), running: nil))
    }

    func testChecksAtMostOnceADay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(checkDue(last: nil, now: now))
        XCTAssertFalse(checkDue(last: now - 3600, now: now))
        XCTAssertTrue(checkDue(last: now - 86_401, now: now))
        // A clock set back doesn't stop checks for good.
        XCTAssertTrue(checkDue(last: now + 86_401, now: now))
    }

    func testBuildsReleaseURLsFromTheVersion() {
        let v = Version("0.3.0")!
        XCTAssertEqual(releasePage(v).absoluteString, "https://github.com/sudovinh/rex-roar/releases/tag/v0.3.0")
        XCTAssertEqual(releaseZip(v).absoluteString, "https://github.com/sudovinh/rex-roar/releases/download/v0.3.0/RexRoar-0.3.0.zip")
    }

    // MARK: Install kind

    let home = URL(fileURLWithPath: "/Users/me")
    let config = URL(fileURLWithPath: "/Users/me/.config/rex")

    func testNixOwnsItsApp() {
        for path in ["/nix/store/abc-rex-roar/Applications/Rex Roar.app", "/Applications/Nix Apps/Rex Roar.app", "/Users/me/Applications/Home Manager Apps/Rex Roar.app"] {
            XCTAssertEqual(installKind(app: URL(fileURLWithPath: path), home: home, configDir: config, signedRelease: false, isReleaseClone: { _ in true }), .nix, path)
        }
    }

    func testInstallScriptLayout() {
        let app = URL(fileURLWithPath: "/Users/me/Applications/Rex Roar.app")
        XCTAssertEqual(
            installKind(app: app, home: home, configDir: config, signedRelease: true, isReleaseClone: { $0.path == "/Users/me/.config/rex/rex-roar" }),
            .script(plugin: URL(fileURLWithPath: "/Users/me/.config/rex/rex-roar")))
        // No release clone beside init.lua: the plugin is loaded some other way, or follows a branch.
        XCTAssertEqual(installKind(app: app, home: home, configDir: config, signedRelease: true, isReleaseClone: { _ in false }), .other)
        XCTAssertEqual(installKind(app: app, home: home, configDir: nil, signedRelease: true, isReleaseClone: { _ in true }), .other)
    }

    func testALocalBuildOnlyLinks() {
        let app = URL(fileURLWithPath: "/Users/me/Applications/Rex Roar.app")
        XCTAssertEqual(installKind(app: app, home: home, configDir: config, signedRelease: false, isReleaseClone: { _ in true }), .other)
    }

    func testAnythingElseOnlyLinks() {
        for path in ["/Users/me/code/rex-roar/.build/Rex Roar.app", "/Applications/Rex Roar.app", "/Users/me/Applications/Other.app"] {
            XCTAssertEqual(installKind(app: URL(fileURLWithPath: path), home: home, configDir: config, signedRelease: true, isReleaseClone: { _ in true }), .other, path)
        }
    }

    // MARK: Signature

    func testRequiresOurDeveloperID() {
        // Anchored to Apple: a certificate that only claims our team doesn't satisfy it.
        XCTAssertTrue(releaseRequirement.hasPrefix("anchor apple generic and "))
        XCTAssertTrue(releaseRequirement.contains(#"identifier "com.sudovinh.rex-roar""#))
        XCTAssertTrue(releaseRequirement.contains(#"certificate leaf[subject.OU] = "3EG86HNY22""#))
    }

    func testFindsThePluginInTheConfig() {
        let loaded = Data(#"{"path":"/x/init.lua","actions":[{"name":"amber"},{"name":"roar_start"}]}"#.utf8)
        XCTAssertTrue(configLoadsPlugin(loaded))
        XCTAssertFalse(configLoadsPlugin(Data(#"{"actions":[{"name":"amber","title":"roar_start"}]}"#.utf8)))
        XCTAssertFalse(configLoadsPlugin(Data("junk".utf8)))
    }

    func testOriginMustBeRexRoar() {
        for good in ["https://github.com/sudovinh/rex-roar", "https://github.com/sudovinh/rex-roar.git", "git@github.com:sudovinh/rex-roar.git"] {
            XCTAssertTrue(rexRoarOrigin(good), good)
        }
        for bad in ["https://github.com/evil/rex-roar", "https://github.com/sudovinh/rex-roar-fork", ""] {
            XCTAssertFalse(rexRoarOrigin(bad), bad)
        }
    }

    // MARK: Updating the plugin clone

    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("rex-roar-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    func git(_ args: String..., in dir: URL) throws -> String {
        // The developer's own git config (signing, hooks) stays out of the tests.
        try runGit(["-C", dir.path, "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args)
    }

    /// An upstream with tags v0.1.0 and v0.2.0, and a clone detached at v0.1.0 as install.sh leaves it.
    func makeClone() throws -> (upstream: URL, clone: URL) {
        let upstream = tmp.appendingPathComponent("upstream")
        try FileManager.default.createDirectory(at: upstream, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: upstream)
        for v in ["0.1.0", "0.2.0"] {
            try Data(v.utf8).write(to: upstream.appendingPathComponent("VERSION"))
            try git("add", "VERSION", in: upstream)
            try git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", v, in: upstream)
            try git("tag", "v\(v)", in: upstream)
        }
        let clone = tmp.appendingPathComponent("rex-roar")
        try runGit(["clone", "-q", upstream.path, clone.path])
        try git("-c", "advice.detachedHead=false", "checkout", "-q", "--detach", "v0.1.0", in: clone)
        return (upstream, clone)
    }

    func commit(_ ref: String, in dir: URL) throws -> String {
        try git("rev-parse", "\(ref)^{commit}", in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testMovesTheCloneToTheTag() throws {
        let (upstream, clone) = try makeClone()
        let old = try updatePlugin(at: clone, to: Version("0.2.0")!, commit: commit("v0.2.0", in: upstream), originOK: { _ in true })
        XCTAssertEqual(try String(contentsOf: clone.appendingPathComponent("VERSION")), "0.2.0")
        try restorePlugin(at: clone, head: old)
        XCTAssertEqual(try String(contentsOf: clone.appendingPathComponent("VERSION")), "0.1.0")
    }

    func testRefusesATagAtAnotherCommit() throws {
        let (upstream, clone) = try makeClone()
        XCTAssertThrowsError(try updatePlugin(at: clone, to: Version("0.2.0")!, commit: commit("v0.1.0", in: upstream), originOK: { _ in true })) { error in
            XCTAssertEqual(error as? UpdateError, .wrongCommit)
        }
        XCTAssertEqual(try String(contentsOf: clone.appendingPathComponent("VERSION")), "0.1.0")
    }

    func testRefusesACloneWithLocalChanges() throws {
        let (upstream, clone) = try makeClone()
        try Data("mine".utf8).write(to: clone.appendingPathComponent("VERSION"))
        XCTAssertThrowsError(try updatePlugin(at: clone, to: Version("0.2.0")!, commit: commit("v0.2.0", in: upstream), originOK: { _ in true }))
    }

    func testRefusesAnotherOrigin() throws {
        let (upstream, clone) = try makeClone()
        XCTAssertThrowsError(try updatePlugin(at: clone, to: Version("0.2.0")!, commit: commit("v0.2.0", in: upstream)))
    }

    func testRefusesAMissingTag() throws {
        let (upstream, clone) = try makeClone()
        XCTAssertThrowsError(try updatePlugin(at: clone, to: Version("9.9.9")!, commit: commit("v0.2.0", in: upstream), originOK: { _ in true }))
        XCTAssertEqual(try String(contentsOf: clone.appendingPathComponent("VERSION")), "0.1.0")
    }

    func testLeavesABranchCloneAlone() throws {
        let (upstream, clone) = try makeClone()
        try git("checkout", "-q", "main", in: clone)
        XCTAssertFalse(detachedClone(clone))
        XCTAssertThrowsError(try updatePlugin(at: clone, to: Version("0.2.0")!, commit: commit("v0.2.0", in: upstream), originOK: { _ in true })) { error in
            XCTAssertEqual(error as? UpdateError, .onBranch)
        }
    }

    func testKnowsADetachedClone() throws {
        let (_, clone) = try makeClone()
        XCTAssertTrue(detachedClone(clone))
        XCTAssertFalse(detachedClone(tmp))
    }

    // MARK: Swapping the app

    func testSwapsTheAppInPlace() throws {
        let old = tmp.appendingPathComponent("Rex Roar.app")
        let new = tmp.appendingPathComponent("new/Rex Roar.app")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old.appendingPathComponent("marker"))
        try Data("new".utf8).write(to: new.appendingPathComponent("marker"))
        try swapApp(at: old, with: new)
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("marker")), "new")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.path).sorted(), ["Rex Roar.app", "new"])
    }

    // MARK: Checking the download

    /// A tiny app bundle signed ad hoc, like a local build.
    func makeApp(version: String, commit: String? = nil) throws -> URL {
        let app = tmp.appendingPathComponent("Rex Roar.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("RexRoar"))
        var plist: [String: Any] = [
            "CFBundleExecutable": "RexRoar", "CFBundleIdentifier": "com.sudovinh.rex-roar",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version,
        ]
        if let commit { plist["RexRoarCommit"] = commit }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        _ = try RexRoarCore.run(URL(fileURLWithPath: "/usr/bin/codesign"), ["--force", "--sign", "-", app.path])
        return app
    }

    func testRefusesAnAdHocSignedApp() throws {
        let app = try makeApp(version: "0.3.0")
        XCTAssertThrowsError(try verifyApp(app, version: Version("0.3.0")!)) { error in
            XCTAssertEqual(error as? UpdateError, .notSignedByUs)
        }
    }

    func testRefusesTheWrongVersion() throws {
        let app = try makeApp(version: "0.2.0")
        XCTAssertThrowsError(try verifyApp(app, version: Version("0.3.0")!)) { error in
            XCTAssertEqual(error as? UpdateError, .wrongVersion)
        }
    }

    func testRefusesAnUnsignedApp() throws {
        let app = try makeApp(version: "0.3.0")
        try Data("changed".utf8).write(to: app.appendingPathComponent("Contents/MacOS/RexRoar"))
        XCTAssertThrowsError(try verifyApp(app, version: Version("0.3.0")!)) { error in
            XCTAssertEqual(error as? UpdateError, .badSignature)
        }
    }

    func testReadsTheCommitTheAppWasBuiltFrom() throws {
        XCTAssertNil(appCommit(try makeApp(version: "0.3.0")))
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("Rex Roar.app"))
        let sha = String(repeating: "a", count: 40)
        XCTAssertEqual(appCommit(try makeApp(version: "0.3.0", commit: sha)), sha)
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("Rex Roar.app"))
        XCTAssertNil(appCommit(try makeApp(version: "0.3.0", commit: "main")))
    }

    func testAnAdHocAppIsNotARelease() throws {
        XCTAssertFalse(signedRelease(try makeApp(version: "0.3.0")))
    }

    // MARK: Running tools

    func testStopsAToolThatHangs() {
        let start = Date()
        XCTAssertThrowsError(try RexRoarCore.run(URL(fileURLWithPath: "/bin/sleep"), ["30"], timeout: 0.5))
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testGitNeverPrompts() throws {
        XCTAssertEqual(gitEnvironment["GIT_TERMINAL_PROMPT"], "0")
        XCTAssertEqual(gitEnvironment["GIT_SSH_COMMAND"], "ssh -o BatchMode=yes")
        let printed = try RexRoarCore.run(URL(fileURLWithPath: "/usr/bin/env"), [], environment: gitEnvironment)
        XCTAssertTrue(printed.contains("GIT_TERMINAL_PROMPT=0"))
    }
}
