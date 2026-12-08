import XCTest
@testable import GluonKit

final class ProfileLayoutTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func layout(variant: WineVariant = .codeWeavers, login: String = "douglas") -> ProfileLayout {
        ProfileLayout(variant: variant, login: login, ops: Ops(stderr: { _ in }))
    }
    func users() -> String { FileSystem.join(tmp, "pfx", "drive_c", "users") }
    func fullSetup(_ l: ProfileLayout) { l.ensureSteamuser(FileSystem.join(tmp, "pfx")); l.ensureRealShellDirs(FileSystem.join(tmp, "pfx")); l.ensureLegacyUserPaths(FileSystem.join(tmp, "pfx")) }

    func testProfileNames() {
        XCTAssertEqual(layout().profileNames, ["crossover", "douglas"])
        XCTAssertEqual(layout(variant: .upstream).profileNames, ["douglas", "crossover"])
        XCTAssertEqual(layout(login: "steamuser").profileNames, ["crossover"])
        XCTAssertEqual(layout(login: "crossover").profileNames, ["crossover"])
        XCTAssertEqual(layout(login: "").profileNames, ["crossover"])
    }

    func testFreshPrefixIsLeftAlone() {
        mkdir(users())
        layout().ensureSteamuser(FileSystem.join(tmp, "pfx"))
        XCTAssertEqual(snapshot(users()), [])
    }

    func testInvertedLayoutIsSwapped() {
        // Legacy inverted layout: real steamuser, crossover -> steamuser. Must become real crossover, steamuser -> crossover.
        write(FileSystem.join(users(), "steamuser", "Documents", "save.dat"), "data")
        link("steamuser", FileSystem.join(users(), "crossover"))
        layout().ensureSteamuser(FileSystem.join(tmp, "pfx"))
        XCTAssertFalse(FileSystem.isLink(FileSystem.join(users(), "crossover")))
        XCTAssertTrue(FileSystem.isDir(FileSystem.join(users(), "crossover")))
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(users(), "steamuser")), "crossover")
        XCTAssertEqual(String(decoding: FileSystem.readBytes(FileSystem.join(users(), "crossover", "Documents", "save.dat"))!, as: UTF8.self), "data")
    }

    func testLoginAliasSymlinkIsCreated() {
        // $USER profile that exists as a real directory is merged into the primary and replaced by a symlink.
        write(FileSystem.join(users(), "crossover", "a.txt"), "A")
        write(FileSystem.join(users(), "douglas", "b.txt"), "B")
        link("crossover", FileSystem.join(users(), "steamuser"))
        layout().ensureSteamuser(FileSystem.join(tmp, "pfx"))
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(users(), "douglas")), "crossover")
        XCTAssertTrue(FileSystem.exists(FileSystem.join(users(), "crossover", "b.txt")))
        XCTAssertTrue(FileSystem.exists(FileSystem.join(users(), "crossover", "a.txt")))
    }

    func testTwoRealProfilesAreMergedNothingDeleted() {
        write(FileSystem.join(users(), "steamuser", "same.txt"), "from steamuser")
        write(FileSystem.join(users(), "steamuser", "only-steam.txt"), "x")
        write(FileSystem.join(users(), "crossover", "same.txt"), "from crossover")
        layout().ensureSteamuser(FileSystem.join(tmp, "pfx"))
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(users(), "steamuser")), "crossover")
        XCTAssertEqual(String(decoding: FileSystem.readBytes(FileSystem.join(users(), "crossover", "same.txt"))!, as: UTF8.self), "from crossover")
        XCTAssertTrue(FileSystem.exists(FileSystem.join(users(), "crossover", "only-steam.txt")))
        // the losing copy is in the backup directory, not deleted
        let backups = try! FileSystem.directoryEntries(FileSystem.join(tmp, "pfx", "gluon-profile-backup"))
        XCTAssertEqual(backups.count, 1)
        let conflict = FileSystem.join(tmp, "pfx", "gluon-profile-backup", backups[0], "steamuser", "same.txt")
        XCTAssertEqual(String(decoding: FileSystem.readBytes(conflict)!, as: UTF8.self), "from steamuser")
    }

    func testIdempotent() {
        write(FileSystem.join(users(), "steamuser", "Documents", "x"), "1")
        link("steamuser", FileSystem.join(users(), "crossover"))
        fullSetup(layout())
        let first = snapshot(FileSystem.join(tmp, "pfx"))
        fullSetup(layout())
        XCTAssertEqual(snapshot(FileSystem.join(tmp, "pfx")), first)
    }

    func testShellLinksLeavingThePrefixBecomeRealDirsTargetUntouched() {
        let machome = FileSystem.join(tmp, "machome")
        write(FileSystem.join(machome, "Documents", "precious.txt"), "keep")
        let profile = FileSystem.join(users(), "crossover")
        mkdir(FileSystem.join(profile, "AppData"))
        link(FileSystem.join(machome, "Documents"), FileSystem.join(profile, "Documents"))
        mkdir(FileSystem.join(profile, "Games")); link("Games", FileSystem.join(profile, "Alias"))                 // inside the prefix: left alone
        layout().ensureRealShellDirs(FileSystem.join(tmp, "pfx"))
        XCTAssertFalse(FileSystem.isLink(FileSystem.join(profile, "Documents")))
        XCTAssertTrue(FileSystem.isDir(FileSystem.join(profile, "Documents")))
        XCTAssertEqual(try! FileSystem.directoryEntries(FileSystem.join(profile, "Documents")), [])
        XCTAssertTrue(FileSystem.exists(FileSystem.join(machome, "Documents", "precious.txt")))   // target never touched
        XCTAssertTrue(FileSystem.isLink(FileSystem.join(profile, "Alias")))
        for d in ["Saved Games", "AppData/Local", "AppData/Roaming"] { XCTAssertTrue(FileSystem.isDir(FileSystem.join(profile, d))) }
    }

    func testLegacyLinkMergeWithBackups() {
        let profile = FileSystem.join(users(), "crossover")
        let old = Date(timeIntervalSince1970: 1_000_000), new = Date(timeIntervalSince1970: 2_000_000)
        write(FileSystem.join(profile, "My Documents", "newer.txt"), "legacy newer", mtime: new)
        write(FileSystem.join(profile, "Documents", "newer.txt"), "modern older", mtime: old)
        write(FileSystem.join(profile, "My Documents", "older.txt"), "legacy older", mtime: old)
        write(FileSystem.join(profile, "Documents", "older.txt"), "modern newer", mtime: new)
        write(FileSystem.join(profile, "My Documents", "dupe.txt"), "same")
        write(FileSystem.join(profile, "Documents", "dupe.txt"), "same")
        write(FileSystem.join(profile, "My Documents", "moved.txt"), "moved")
        write(FileSystem.join(profile, "Application Data", "app.cfg"), "cfg")
        layout().ensureLegacyUserPaths(FileSystem.join(tmp, "pfx"))
        func read(_ p: String) -> String { String(decoding: FileSystem.readBytes(p) ?? [], as: UTF8.self) }
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(profile, "My Documents")), "Documents")
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(profile, "Application Data")), "AppData/Roaming")
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(profile, "Local Settings", "Application Data")), "../AppData/Local")
        XCTAssertEqual(read(FileSystem.join(profile, "Documents", "newer.txt")), "legacy newer")   // newer mtime wins
        XCTAssertEqual(read(FileSystem.join(profile, "Documents", "older.txt")), "modern newer")
        XCTAssertEqual(read(FileSystem.join(profile, "Documents", "dupe.txt")), "same")
        XCTAssertEqual(read(FileSystem.join(profile, "Documents", "moved.txt")), "moved")
        XCTAssertEqual(read(FileSystem.join(profile, "AppData", "Roaming", "app.cfg")), "cfg")
        // the losers went to the backup dir, nothing was deleted
        let b = FileSystem.join(tmp, "pfx", "gluon-profile-backup")
        let stamp = try! FileSystem.directoryEntries(b)[0]
        XCTAssertEqual(read(FileSystem.join(b, stamp, "My Documents", "newer.txt")), "modern older")
        XCTAssertEqual(read(FileSystem.join(b, stamp, "My Documents", "older.txt")), "legacy older")
    }
}
