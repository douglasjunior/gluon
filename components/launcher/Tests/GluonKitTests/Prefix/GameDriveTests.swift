import XCTest
@testable import GluonKit

final class GameDriveTests: XCTestCase {
    private var tmp = ""
    private var library = ""
    private var game = ""
    private var prefix = ""
    private var drive = ""

    override func setUp() {
        tmp = makeTemp()
        library = FileSystem.join(tmp, "Library/Application Support/Steam")
        game = FileSystem.join(library, "steamapps/common/My Game – Édition")
        prefix = FileSystem.join(tmp, "pfx")
        drive = FileSystem.join(prefix, "dosdevices/s:")
        mkdir(game)
        mkdir(FileSystem.join(prefix, "dosdevices"))
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    /// What Steam and the enabler's CEG steps pass: the game's install path.
    private func steamEnv(_ extra: [String: String] = [:]) -> [String: String] {
        ["STEAM_COMPAT_INSTALL_PATH": game].merging(extra) { _, new in new }
    }

    /// As `PrefixSetup.prepare` does: the library from the environment, then the drive.
    @discardableResult
    private func sync(_ env: [String: String], dryRun: Bool = false) -> Ops {
        let ops = Ops(dryRun: dryRun, stderr: { _ in })
        GameDrive.sync(library: GameLibrary.lookup(env: env), env: env, prefix: prefix, ops: ops)
        return ops
    }

    private func prepareRequest(_ env: [String: String]) -> PrefixSetup.Request {
        mkdir(FileSystem.join(prefix, "drive_c"))
        let launch = ["SteamAppId": "5", "GLUON_APP_SUPPORT": FileSystem.join(tmp, "support")]
        let context = makeContext(tmp, env.merging(launch) { own, _ in own })
        return PrefixSetup.Request(ctx: context, env: context.env, wine: ["/nonexistent-wine"], prefix: prefix,
                                   backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .wined3d),
                                   switchesPrefix: true)
    }

    // MARK: Pure: what to do

    func testTheDriveIsTheGamesLibrary() {
        XCTAssertEqual(GameDrive.target(library: .found(GameLibrary(root: library)), env: [:]), .link(library))
    }

    func testAGameWithoutAUsableLibraryHasNoDrive() {
        XCTAssertEqual(GameDrive.target(library: .noLibrary, env: [:]), .remove)
        XCTAssertEqual(GameDrive.target(library: .unusable(root: library), env: [:]), .remove)
    }

    func testALaunchThatNamesNoGameLeavesTheDriveAsItIs() {
        XCTAssertEqual(GameDrive.target(library: .noGame, env: [:]), .keep)
    }

    func testTheSwitchTurnsTheDriveOff() {
        let found = GameLibrary.Lookup.found(GameLibrary(root: library))
        XCTAssertEqual(GameDrive.target(library: found, env: ["GLUON_GAME_DRIVE": "0"]), .remove)
        XCTAssertEqual(GameDrive.target(library: .noGame, env: ["GLUON_GAME_DRIVE": "0"]), .remove)
        XCTAssertEqual(GameDrive.target(library: found, env: ["GLUON_GAME_DRIVE": "1"]), .link(library))
        XCTAssertEqual(GameDrive.target(library: found, env: ["GLUON_GAME_DRIVE": ""]), .link(library))
    }

    // MARK: The link

    func testTheDriveIsCreated() {
        sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testADriveThatPointsElsewhereIsReplaced() {
        link(FileSystem.join(tmp, "old"), drive)
        sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testAnUpToDateDriveIsLeftAlone() throws {
        link(library, drive)
        let before = try XCTUnwrap(FileSystem.statInfo(drive, follow: false))
        sync(steamEnv())
        let after = try XCTUnwrap(FileSystem.statInfo(drive, follow: false))
        XCTAssertEqual(after.st_ino, before.st_ino)
        XCTAssertEqual(after.st_mtimespec.tv_nsec, before.st_mtimespec.tv_nsec)
        XCTAssertEqual(after.st_mtimespec.tv_sec, before.st_mtimespec.tv_sec)
    }

    func testARelativeLinkIsReplacedByTheAbsoluteTarget() {
        link("../../Library", drive)
        sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    /// The `run` the enabler starts for a CEG step (ADR 0055) carries the install path and nothing else of Steam's.
    func testARunWithOnlyTheInstallPathKeepsTheDrive() {
        link(library, drive)
        sync(["STEAM_COMPAT_INSTALL_PATH": game])
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testARunWithoutSteamsVariablesKeepsTheDrive() {
        link(library, drive)
        sync([:])
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testWithoutALibraryTheDriveOfAnEarlierGameIsRemoved() {
        link(library, drive)
        sync(["STEAM_COMPAT_INSTALL_PATH": FileSystem.join(tmp, "elsewhere/Game")])
        XCTAssertFalse(FileSystem.entryExists(drive))
    }

    func testTurnedOffTheDriveIsRemoved() {
        link(library, drive)
        sync(steamEnv(["GLUON_GAME_DRIVE": "0"]))
        XCTAssertFalse(FileSystem.entryExists(drive))
    }

    func testWithoutAGameNothingIsCreated() {
        sync([:])
        XCTAssertFalse(FileSystem.entryExists(drive))
    }

    func testOtherDrivesAreNeverTouched() {
        link("/", FileSystem.join(prefix, "dosdevices/z:"))
        link(FileSystem.join(tmp, "t"), FileSystem.join(prefix, "dosdevices/t:"))
        sync(steamEnv())
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(prefix, "dosdevices/z:")), "/")
        XCTAssertEqual(FileSystem.readlink(FileSystem.join(prefix, "dosdevices/t:")), FileSystem.join(tmp, "t"))
    }

    func testARealFolderNamedLikeTheDriveIsKeptAndReported() {
        mkdir(drive)
        var notices: [String] = []
        GameDrive.sync(library: GameLibrary.lookup(env: steamEnv()), env: steamEnv(), prefix: prefix,
                       ops: Ops(stderr: { notices.append($0) }))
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

    // MARK: From PrefixSetup

    func testPreparingAPrefixSetsUpTheDrive() throws {
        write(FileSystem.join(prefix, PrefixSlots.bootMarkerName))
        try PrefixSetup.prepare(prepareRequest(steamEnv()), ops: Ops(stderr: { _ in }, runner: { _, _, _ in 0 }))
        XCTAssertEqual(FileSystem.readlink(drive), library)
    }

    func testAFailureIsANoticeAndTheLaunchGoesOn() throws {
        write(FileSystem.join(prefix, PrefixSlots.bootMarkerName))
        try FileManager.default.removeItem(atPath: FileSystem.join(prefix, "dosdevices"))
        FileManager.default.createFile(atPath: FileSystem.join(prefix, "dosdevices"), contents: nil)
        var notices: [String] = []
        try PrefixSetup.prepare(prepareRequest(steamEnv()),
                                ops: Ops(stderr: { notices.append($0) }, runner: { _, _, _ in 0 }))
        XCTAssertTrue(notices.contains { $0.hasPrefix("gluon: could not set up the game drive at \(drive)") })
    }
}
