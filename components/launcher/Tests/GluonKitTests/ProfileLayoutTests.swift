import XCTest
@testable import GluonKit

final class ProfileLayoutTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func layout(variant: String = "cx", login: String = "douglas") -> ProfileLayout {
        ProfileLayout(variant: variant, login: login, ops: Ops(stderr: { _ in }))
    }
    func users() -> String { FS.join(tmp, "pfx", "drive_c", "users") }
    func fullSetup(_ l: ProfileLayout) { l.ensureSteamuser(FS.join(tmp, "pfx")); l.ensureRealShellDirs(FS.join(tmp, "pfx")); l.ensureLegacyUserPaths(FS.join(tmp, "pfx")) }

    func testProfileNames() {
        XCTAssertEqual(layout().profileNames, ["crossover", "douglas"])
        XCTAssertEqual(layout(variant: "upstream").profileNames, ["douglas", "crossover"])
        XCTAssertEqual(layout(login: "steamuser").profileNames, ["crossover"])
        XCTAssertEqual(layout(login: "crossover").profileNames, ["crossover"])
        XCTAssertEqual(layout(login: "").profileNames, ["crossover"])
    }

    func testFreshPrefixIsLeftAlone() {
        mkdir(users())
        layout().ensureSteamuser(FS.join(tmp, "pfx"))
        XCTAssertEqual(snapshot(users()), [])
    }

    func testInvertedLayoutIsSwapped() {
        // NotProton layout: real steamuser, crossover -> steamuser. Must become real crossover, steamuser -> crossover.
        write(FS.join(users(), "steamuser", "Documents", "save.dat"), "data")
        link("steamuser", FS.join(users(), "crossover"))
        layout().ensureSteamuser(FS.join(tmp, "pfx"))
        XCTAssertFalse(FS.isLink(FS.join(users(), "crossover")))
        XCTAssertTrue(FS.isDir(FS.join(users(), "crossover")))
        XCTAssertEqual(FS.readlink(FS.join(users(), "steamuser")), "crossover")
        XCTAssertEqual(String(decoding: FS.readBytes(FS.join(users(), "crossover", "Documents", "save.dat"))!, as: UTF8.self), "data")
    }

    func testLoginAliasSymlinkIsCreated() {
        // $USER profile that exists as a real directory is merged into the primary and replaced by a symlink.
        write(FS.join(users(), "crossover", "a.txt"), "A")
        write(FS.join(users(), "douglas", "b.txt"), "B")
        link("crossover", FS.join(users(), "steamuser"))
        layout().ensureSteamuser(FS.join(tmp, "pfx"))
        XCTAssertEqual(FS.readlink(FS.join(users(), "douglas")), "crossover")
        XCTAssertTrue(FS.exists(FS.join(users(), "crossover", "b.txt")))
        XCTAssertTrue(FS.exists(FS.join(users(), "crossover", "a.txt")))
    }

    func testTwoRealProfilesAreMergedNothingDeleted() {
        write(FS.join(users(), "steamuser", "same.txt"), "from steamuser")
        write(FS.join(users(), "steamuser", "only-steam.txt"), "x")
        write(FS.join(users(), "crossover", "same.txt"), "from crossover")
        layout().ensureSteamuser(FS.join(tmp, "pfx"))
        XCTAssertEqual(FS.readlink(FS.join(users(), "steamuser")), "crossover")
        XCTAssertEqual(String(decoding: FS.readBytes(FS.join(users(), "crossover", "same.txt"))!, as: UTF8.self), "from crossover")
        XCTAssertTrue(FS.exists(FS.join(users(), "crossover", "only-steam.txt")))
        // the losing copy is in the backup directory, not deleted
        let backups = try! FS.listdir(FS.join(tmp, "pfx", "gluon-profile-backup"))
        XCTAssertEqual(backups.count, 1)
        let conflict = FS.join(tmp, "pfx", "gluon-profile-backup", backups[0], "steamuser", "same.txt")
        XCTAssertEqual(String(decoding: FS.readBytes(conflict)!, as: UTF8.self), "from steamuser")
    }

    func testIdempotent() {
        write(FS.join(users(), "steamuser", "Documents", "x"), "1")
        link("steamuser", FS.join(users(), "crossover"))
        fullSetup(layout())
        let first = snapshot(FS.join(tmp, "pfx"))
        fullSetup(layout())
        XCTAssertEqual(snapshot(FS.join(tmp, "pfx")), first)
    }

    func testShellLinksLeavingThePrefixBecomeRealDirsTargetUntouched() {
        let machome = FS.join(tmp, "machome")
        write(FS.join(machome, "Documents", "precious.txt"), "keep")
        let profile = FS.join(users(), "crossover")
        mkdir(FS.join(profile, "AppData"))
        link(FS.join(machome, "Documents"), FS.join(profile, "Documents"))
        mkdir(FS.join(profile, "Games")); link("Games", FS.join(profile, "Alias"))                 // inside the prefix: left alone
        layout().ensureRealShellDirs(FS.join(tmp, "pfx"))
        XCTAssertFalse(FS.isLink(FS.join(profile, "Documents")))
        XCTAssertTrue(FS.isDir(FS.join(profile, "Documents")))
        XCTAssertEqual(try! FS.listdir(FS.join(profile, "Documents")), [])
        XCTAssertTrue(FS.exists(FS.join(machome, "Documents", "precious.txt")))   // target never touched
        XCTAssertTrue(FS.isLink(FS.join(profile, "Alias")))
        for d in ["Saved Games", "AppData/Local", "AppData/Roaming"] { XCTAssertTrue(FS.isDir(FS.join(profile, d))) }
    }

    func testLegacyLinkMergeWithBackups() {
        let profile = FS.join(users(), "crossover")
        let old = Date(timeIntervalSince1970: 1_000_000), new = Date(timeIntervalSince1970: 2_000_000)
        write(FS.join(profile, "My Documents", "newer.txt"), "legacy newer", mtime: new)
        write(FS.join(profile, "Documents", "newer.txt"), "modern older", mtime: old)
        write(FS.join(profile, "My Documents", "older.txt"), "legacy older", mtime: old)
        write(FS.join(profile, "Documents", "older.txt"), "modern newer", mtime: new)
        write(FS.join(profile, "My Documents", "dupe.txt"), "same")
        write(FS.join(profile, "Documents", "dupe.txt"), "same")
        write(FS.join(profile, "My Documents", "moved.txt"), "moved")
        write(FS.join(profile, "Application Data", "app.cfg"), "cfg")
        layout().ensureLegacyUserPaths(FS.join(tmp, "pfx"))
        func read(_ p: String) -> String { String(decoding: FS.readBytes(p) ?? [], as: UTF8.self) }
        XCTAssertEqual(FS.readlink(FS.join(profile, "My Documents")), "Documents")
        XCTAssertEqual(FS.readlink(FS.join(profile, "Application Data")), "AppData/Roaming")
        XCTAssertEqual(FS.readlink(FS.join(profile, "Local Settings", "Application Data")), "../AppData/Local")
        XCTAssertEqual(read(FS.join(profile, "Documents", "newer.txt")), "legacy newer")   // newer mtime wins
        XCTAssertEqual(read(FS.join(profile, "Documents", "older.txt")), "modern newer")
        XCTAssertEqual(read(FS.join(profile, "Documents", "dupe.txt")), "same")
        XCTAssertEqual(read(FS.join(profile, "Documents", "moved.txt")), "moved")
        XCTAssertEqual(read(FS.join(profile, "AppData", "Roaming", "app.cfg")), "cfg")
        // the losers went to the backup dir, nothing was deleted
        let b = FS.join(tmp, "pfx", "gluon-profile-backup")
        let stamp = try! FS.listdir(b)[0]
        XCTAssertEqual(read(FS.join(b, stamp, "My Documents", "newer.txt")), "modern older")
        XCTAssertEqual(read(FS.join(b, stamp, "My Documents", "older.txt")), "legacy older")
    }

    // MARK: parity with the Python implementation on the same fixtures

    /// Runs launcher/gluon's ensure_* functions (Python) on a copy and compares the resulting trees.
    func testMatchesPythonOnFixtures() throws {
        guard let py = which("python3") else { throw XCTSkip("python3 not available") }
        let script = FS.join(repoRoot, "launcher", "gluon")
        try XCTSkipUnless(FS.isFile(script), "launcher/gluon not found")
        let fixtures: [(String, (String) -> Void)] = [
            ("inverted", { u in write(FS.join(u, "steamuser/Documents/s.dat"), "d"); link("steamuser", FS.join(u, "crossover")) }),
            ("two-real", { u in write(FS.join(u, "steamuser/a"), "1"); write(FS.join(u, "crossover/a"), "2"); write(FS.join(u, "steamuser/b/c"), "3") }),
            ("alias-dir", { u in write(FS.join(u, "crossover/a"), "1"); write(FS.join(u, "tester/b"), "2"); link("crossover", FS.join(u, "steamuser")) }),
            ("legacy", { u in
                let p = FS.join(u, "crossover")
                write(FS.join(p, "My Documents/f"), "l", mtime: Date(timeIntervalSince1970: 5e8)); write(FS.join(p, "Documents/f"), "m", mtime: Date(timeIntervalSince1970: 6e8))
                write(FS.join(p, "Application Data/x"), "x"); mkdir(FS.join(p, "Local Settings/Application Data")); link("crossover", FS.join(u, "steamuser")) }),
            ("shell-links", { u in
                mkdir(FS.join(u, "crossover/AppData")); link("/tmp", FS.join(u, "crossover/Documents")); link("/tmp", FS.join(u, "crossover/AppData/Local")); link("crossover", FS.join(u, "steamuser")) }),
            ("fresh", { u in mkdir(u) }),
        ]
        for (name, make) in fixtures {
            let a = FS.join(tmp, name, "swift"), b = FS.join(tmp, name, "python")
            for root in [a, b] { make(FS.join(root, "drive_c", "users")) }
            let l = layout(variant: "cx", login: "tester")
            fullSetup2(l, a)
            let code = """
            import importlib.machinery, sys
            m = importlib.machinery.SourceFileLoader("gluonpy", sys.argv[1]).load_module()
            m.VARIANT = "cx"; m.getpass.getuser = lambda: "tester"
            m.ensure_steamuser(sys.argv[2]); m.ensure_real_shell_dirs(sys.argv[2]); m.ensure_legacy_user_paths(sys.argv[2])
            """
            let (rc, _, err) = runProcess(py, ["-I", "-B", "-c", code, script, b], env: ["PATH": "/usr/bin"])
            XCTAssertEqual(rc, 0, err)
            XCTAssertEqual(snapshot(a), snapshot(b), "fixture \(name)")
        }
    }
    func fullSetup2(_ l: ProfileLayout, _ prefix: String) { l.ensureSteamuser(prefix); l.ensureRealShellDirs(prefix); l.ensureLegacyUserPaths(prefix) }
}
