import XCTest
@testable import GluonKit

final class GameDriveTests: XCTestCase {
    private var tmp = ""
    private var steamapps = ""
    private var game = ""
    private var prefix = ""
    private var drive = ""

    override func setUp() {
        tmp = makeTemp()
        steamapps = FileSystem.join(tmp, "Library/Application Support/Steam/steamapps")
        game = FileSystem.join(steamapps, "common/Crash Bandicoot - N Sane Trilogy")
        prefix = FileSystem.join(tmp, "pfx")
        drive = FileSystem.join(prefix, "dosdevices/s:")
        mkdir(game)
        mkdir(FileSystem.join(prefix, "dosdevices"))
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private var library: String { FileSystem.dirname(steamapps) }

    private func steamEnv(_ extra: [String: String] = [:]) -> [String: String] {
        ["STEAM_COMPAT_INSTALL_PATH": game, "STEAM_COMPAT_LIBRARY_PATHS": steamapps]
            .merging(extra) { _, new in new }
    }

    private func sync(_ env: [String: String], dryRun: Bool = false) -> Ops {
        let ops = Ops(dryRun: dryRun, stderr: { _ in })
        GameDrive.sync(env: env, prefix: prefix, ops: ops)
        return ops
    }

    // MARK: Which folder

    func testTheDriveIsTheParentOfTheLibraryThatHoldsTheGame() {
        XCTAssertEqual(GameDrive.target(env: steamEnv()), library)
    }

    func testTheLibraryIsTheFirstEntryThatContainsTheGame() {
        let other = FileSystem.join(tmp, "Other/steamapps")
        mkdir(other)
        XCTAssertEqual(GameDrive.target(env: steamEnv(["STEAM_COMPAT_LIBRARY_PATHS": "\(other):\(steamapps)"])), library)
    }

    func testAnEntryThatOnlySharesANamePrefixWithTheGameIsNotItsLibrary() {
        let sibling = FileSystem.join(tmp, "Library/Application Support/Steam/steamapps2")
        mkdir(sibling)
        XCTAssertNil(GameDrive.target(env: steamEnv(["STEAM_COMPAT_LIBRARY_PATHS": sibling])))
    }

    func testALibraryReachedThroughASymlinkIsResolved() {
        let alias = FileSystem.join(tmp, "alias")
        link(FileSystem.dirname(steamapps), alias)
        let aliased = FileSystem.join(alias, "steamapps")
        let env = steamEnv(["STEAM_COMPAT_LIBRARY_PATHS": aliased,
                            "STEAM_COMPAT_INSTALL_PATH": FileSystem.join(aliased, "common/Game")])
        XCTAssertEqual(GameDrive.target(env: env), library)
    }

    func testATrailingSlashInTheInstallPathChangesNothing() {
        XCTAssertEqual(GameDrive.target(env: steamEnv(["STEAM_COMPAT_INSTALL_PATH": game + "/"])), library)
    }

    func testWithoutLibraryPathsThereIsNoDrive() {
        var env = steamEnv()
        env["STEAM_COMPAT_LIBRARY_PATHS"] = nil
        XCTAssertNil(GameDrive.target(env: env))
    }

    func testNoInstallPathOrNoMatchingLibraryMeansNoDrive() {
        XCTAssertNil(GameDrive.target(env: [:]))
        XCTAssertNil(GameDrive.target(env: steamEnv(["STEAM_COMPAT_INSTALL_PATH": FileSystem.join(tmp, "elsewhere/Game")])))
    }

    func testAFolderThatIsNotCalledSteamappsIsNotALibrary() {
        let notSteamapps = FileSystem.join(tmp, "games")
        mkdir(FileSystem.join(notSteamapps, "Game"))
        let env = ["STEAM_COMPAT_INSTALL_PATH": FileSystem.join(notSteamapps, "Game"),
                   "STEAM_COMPAT_LIBRARY_PATHS": notSteamapps]
        XCTAssertNil(GameDrive.target(env: env))
    }

    func testAParentThatIsNotWritableIsNotUsed() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: library) }
        guard access(library, W_OK) != 0 else { throw XCTSkip("running as a user that ignores permissions") }
        XCTAssertNil(GameDrive.target(env: steamEnv()))
    }

    func testTheSwitchTurnsTheDriveOff() {
        XCTAssertNil(GameDrive.target(env: steamEnv(["GLUON_GAME_DRIVE": "0"])))
        XCTAssertEqual(GameDrive.target(env: steamEnv(["GLUON_GAME_DRIVE": "1"])), library)
        XCTAssertEqual(GameDrive.target(env: steamEnv(["GLUON_GAME_DRIVE": ""])), library)
    }

    // MARK: The link

    func testTheDriveIsCreated() {
        _ = sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testADriveThatPointsElsewhereIsReplaced() {
        link(FileSystem.join(tmp, "old"), drive)
        _ = sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testAnUpToDateDriveIsLeftAlone() throws {
        link(library, drive)
        let before = try XCTUnwrap(FileSystem.statInfo(drive, follow: false))
        _ = sync(steamEnv())
        let after = try XCTUnwrap(FileSystem.statInfo(drive, follow: false))
        XCTAssertEqual(after.st_ino, before.st_ino)
        XCTAssertEqual(after.st_mtimespec.tv_nsec, before.st_mtimespec.tv_nsec)
        XCTAssertEqual(after.st_mtimespec.tv_sec, before.st_mtimespec.tv_sec)
    }

    func testARelativeLinkIsReplacedByTheAbsoluteTarget() throws {
        link("../../Library", drive)
        _ = sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testAFailureIsANoticeAndTheLaunchGoesOn() throws {
        try FileManager.default.removeItem(atPath: FileSystem.join(prefix, "dosdevices"))
        FileManager.default.createFile(atPath: FileSystem.join(prefix, "dosdevices"), contents: nil)
        mkdir(FileSystem.join(prefix, "drive_c"))
        var notices: [String] = []
        let context = makeContext(tmp, steamEnv(["SteamAppId": "5", "GLUON_APP_SUPPORT": FileSystem.join(tmp, "support")]))
        let request = PrefixSetup.Request(ctx: context, env: context.env, wine: ["/nonexistent-wine"], prefix: prefix,
                                          backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .wined3d))
        try PrefixSetup.prepare(request, ops: Ops(stderr: { notices.append($0) }, runner: { _, _, _ in 0 }))
        XCTAssertTrue(notices.contains { $0.hasPrefix("gluon: could not set up the game drive at \(drive)") })
    }

    func testWithoutALibraryTheDriveOfAnEarlierGameIsRemoved() {
        link(library, drive)
        _ = sync(["STEAM_COMPAT_INSTALL_PATH": FileSystem.join(tmp, "elsewhere/Game")])
        XCTAssertFalse(FileSystem.entryExists(drive))
    }

    func testTurnedOffTheDriveIsRemoved() {
        link(library, drive)
        _ = sync(steamEnv(["GLUON_GAME_DRIVE": "0"]))
        XCTAssertFalse(FileSystem.entryExists(drive))
    }

    func testWithoutALibraryNothingIsCreated() {
        _ = sync([:])
        XCTAssertFalse(FileSystem.entryExists(drive))
    }

    func testOtherDrivesAreNeverTouched() {
        link("/", FileSystem.join(prefix, "dosdevices/z:"))
        link(FileSystem.join(tmp, "t"), FileSystem.join(prefix, "dosdevices/t:"))
        _ = sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(prefix, "dosdevices/z:")), "/")
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(prefix, "dosdevices/t:")), FileSystem.join(tmp, "t"))
    }

    func testARealFolderNamedLikeTheDriveIsKeptAndReported() {
        mkdir(drive)
        var notices: [String] = []
        GameDrive.sync(env: steamEnv(), prefix: prefix, ops: Ops(stderr: { notices.append($0) }))
        XCTAssertTrue(FileSystem.isDir(drive) && !FileSystem.isLink(drive))
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices[0].hasPrefix("gluon: could not set up the game drive"))
    }

    func testADryRunReportsTheLinkAndChangesNothing() {
        link(FileSystem.join(tmp, "old"), drive)
        let ops = sync(steamEnv(), dryRun: true)
        XCTAssertEqual(ops.actions, ["unlink \(drive)", "symlink \(drive) -> \(library)"])
        XCTAssertEqual(FileSystem.readlink(drive), FileSystem.join(tmp, "old"))
    }

    func testPreparingAPrefixSetsUpTheDrive() throws {
        mkdir(FileSystem.join(prefix, "drive_c"))
        let context = makeContext(tmp, steamEnv(["SteamAppId": "5", "GLUON_APP_SUPPORT": FileSystem.join(tmp, "support")]))
        let request = PrefixSetup.Request(ctx: context, env: context.env, wine: ["/nonexistent-wine"], prefix: prefix,
                                          backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .wined3d))
        try PrefixSetup.prepare(request, ops: Ops(stderr: { _ in }, runner: { _, _, _ in 0 }))
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }
}
