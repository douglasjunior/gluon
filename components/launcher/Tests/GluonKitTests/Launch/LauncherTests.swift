import XCTest
@testable import GluonKit

final class LauncherTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testVerbsAndUsage() {
        let c = makeContext(tmp)
        var out: [String] = []
        let ops = Ops(dryRun: true, stderr: { out.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon"], ctx: c, ops: ops), 2)
        XCTAssertTrue(out.last!.contains("waitforexitandrun"))
        XCTAssertEqual(Launcher.main(argv: ["gluon", "frobnicate", "a"], ctx: c, ops: ops), 2)
        XCTAssertEqual(out.last, "gluon: unknown verb frobnicate\n")
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getcompatpath", "/x y"], ctx: c, ops: ops), 0)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getnativepath", "C:\\x"], ctx: c, ops: ops), 0)
    }

    func testDryRunNeverTouchesTheFilesystem() {
        let prefix = FileSystem.join(tmp, "cd/pfx")
        let c = makeContext(tmp, ["SteamAppId": "5", "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")])
        let ops = Ops(dryRun: true, stderr: { _ in })
        let rc = Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: c, ops: ops)
        XCTAssertEqual(rc, 0)
        XCTAssertFalse(FileSystem.exists(prefix))
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "home")))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("mkdir -p") && $0.hasSuffix("cd/pfx") })
        XCTAssertTrue(ops.actions.contains { $0.contains("wineboot -u") })
    }

    func testVerbParsing() {
        XCTAssertEqual(Verb(rawValue: "waitforexitandrun"), .waitForExitAndRun)
        XCTAssertEqual(Verb(rawValue: "runinprefix"), .runInPrefix)
        XCTAssertNil(Verb(rawValue: "Run"))
        XCTAssertTrue(Verb.getCompatPath.isPathQuery)
        XCTAssertTrue(Verb.getNativePath.isPathQuery)
        XCTAssertFalse(Verb.run.isPathQuery)
    }

    func testWineCommandWrapsRosettaAndReappliesDyld() {
        let env = ["DYLD_FALLBACK_LIBRARY_PATH": "/l:", "OTHER": "x"]
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, arch: nil),
                       ["/usr/bin/arch", "-x86_64", "/usr/bin/env", "DYLD_FALLBACK_LIBRARY_PATH=/l:", "/rt/bin/wine"])
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, arch: "rosetta").count, 5)
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, arch: "fex"), ["/rt/bin/wine"])
    }

    func testArm64VariantDisablesD3DMetalAndUsesNativeWine() {
        let caps = BackendSelection.Capabilities(variant: .arm64, hasKosmicKrispICD: false,
                                                 hasVulkanDriver: false, hasGPTK: true)
        XCTAssertNotNil(BackendSelection.unavailability(of: .d3dmetal, caps))
        XCTAssertNil(BackendSelection.unavailability(of: .dxmt, caps))
        var env: [String: String] = [:]
        Tuning.applyDefaults(variant: .arm64, to: &env)
        XCTAssertEqual(env[EnvKey.fexCarryExtraEflags], "0")
    }

    func testBridgedCommandOnlyWhenTheBridgeExists() {
        XCTAssertEqual(WineCommand.bridged(wine: ["w"], bridge: "b.exe", args: ["g.exe", "-x"]),
                       ["w", "b.exe", "g.exe", "-x"])
        XCTAssertEqual(WineCommand.bridged(wine: ["w"], bridge: nil, args: ["g.exe"]), ["w", "g.exe"])
    }

    func testDryRunReportShowsOnlyRelevantKeysInByteOrder() {
        let text = DryRunReport.render(env: ["WINEPREFIX": "/p", "HOME": "/h", "GLUON_LOG": "1", "VK_X": "v"],
                                       cmd: ["wine", "a b"], cwd: nil, log: nil, actions: ["mkdir -p /p"])
        XCTAssertEqual(text, """
            == env ==
            GLUON_LOG=1
            VK_X=v
            WINEPREFIX=/p
            == cmd ==
            wine
            a b
            == cwd ==
            (inherit)
            == log ==
            (none)
            == actions ==
            mkdir -p /p

            """)
        let withCwd = DryRunReport.render(env: [:], cmd: [], cwd: "/w", log: "/l", actions: [])
        XCTAssertTrue(withCwd.contains("== cwd ==\n/w\n"))
    }

    func testLastRunLogHonorsGluonAppSupport() {
        let sup = FileSystem.join(tmp, "custom-support")
        let c = makeContext(tmp, ["GLUON_APP_SUPPORT": sup])
        var actions: [String] = []
        let ops = Ops(dryRun: true, stderr: { _ in })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", "/game.exe"], ctx: c, ops: ops), 0)
        actions = ops.actions
        XCTAssertTrue(actions.contains { $0 == "mkdir -p \(sup)" })
    }

    /// A Witcher 3 install whose launcher is replaced by the game, saved as a game with a lower DirectX path chosen,
    /// and a Wine that prints one line. Returns the program Steam asks for.
    private func installReplacedGame(in ctx: Context) -> String {
        let wine = FileSystem.join(ctx.root, "bin/wine")
        write(wine, "#!/bin/sh\necho game-output\n")
        chmod(wine, 0o755)
        let dir = FileSystem.join(tmp, "Witcher3")
        let launcher = FileSystem.join(dir, "REDprelauncher.exe")
        let game = FileSystem.join(dir, "bin/x64_dx12/witcher3.exe")
        write(launcher); write(game)
        var state = GameState()
        state.directX = [.d3d10, .d3d11]
        state.useLowerDirectX = true
        state.exe = FileSystem.absolutePath(game)
        state.exeMtime = FileSystem.mtime(game) ?? 0
        try! state.save(appSupport: ctx.appSupportDir, appId: "292030", ops: Ops(stderr: { _ in }))
        return launcher
    }

    func testLoggedRunStartsTheLogWithEveryLauncherNoticeBeforeTheGamesOutput() throws {
        let c = makeContext(tmp, ["SteamAppId": "292030", "GLUON_D3D9": "dxvk"])
        let launcher = installReplacedGame(in: c)
        var console: [String] = []
        let ops = Ops(stderr: { console.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", launcher], ctx: c, ops: ops), 0)
        let log = String(decoding: FileSystem.readBytes(FileSystem.join(c.appSupportDir, "last-run.log")) ?? [],
                         as: UTF8.self)
        let lines = log.split(separator: "\n").map(String.init)
        let at = { (needle: String) in lines.firstIndex { $0.contains(needle) } }
        let replace = try XCTUnwrap(at("gluon: exe_replace "))
        let lower = try XCTUnwrap(at("gluon: lower DirectX chosen"))
        let fallback = try XCTUnwrap(at("no Vulkan driver available, using wined3d for D3D9"))
        let game = try XCTUnwrap(at("game-output"))
        XCTAssertLessThan(replace, fallback)
        XCTAssertLessThan(fallback, lower)
        XCTAssertLessThan(lower, game)
        XCTAssertEqual(lines.filter { $0.contains("exe_replace") }.count, 1)
        XCTAssertEqual(console, [], "a logged run keeps the launcher's notices out of Steam's console")
    }

    func testRunKeepsNoticesOnStderr() throws {
        let c = makeContext(tmp, ["SteamAppId": "292030", "GLUON_D3D9": "dxvk"])
        let launcher = installReplacedGame(in: c)
        var console: [String] = []
        let ops = Ops(stderr: { console.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "run", launcher], ctx: c, ops: ops), 0)
        XCTAssertTrue(console.contains { $0.hasPrefix("gluon: exe_replace ") })
        XCTAssertFalse(FileSystem.exists(FileSystem.join(c.appSupportDir, "last-run.log")))
    }

    // MARK: Failed runs

    /// A game with two Direct3D generations, run by a Wine that exits with `status`; returns the program.
    private func installGame(in ctx: Context, wineStatus: Int = 1) -> String {
        let wine = FileSystem.join(ctx.root, "bin/wine")
        write(wine, "#!/bin/sh\nexit \(wineStatus)\n")
        chmod(wine, 0o755)
        let exe = FileSystem.join(tmp, "Game/Game.exe")
        write(exe, "MZ\0PE\0\0d3d9.dll\0d3d10.dll\0")
        return exe
    }

    private func savedGame(_ ctx: Context) -> GameState { GameState.load(appSupport: ctx.appSupportDir, appId: "7670") }

    func testAnEarlyFailedRunOfAGameWithALowerPathRecordsTheOffer() {
        let c = makeContext(tmp, ["SteamAppId": "7670"])
        let exe = installGame(in: c)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c, ops: Ops(stderr: { _ in })), 1)
        XCTAssertTrue(savedGame(c).suggestionPending)
    }

    func testAFailedRunWithQuirksOffDescribesNoGame() {
        let c = makeContext(tmp, ["SteamAppId": "7670", "GLUON_NO_QUIRKS": "1"])
        let exe = installGame(in: c)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c, ops: Ops(stderr: { _ in })), 1)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(c.appSupportDir, "games")))
    }

    func testAFailedRunWhereSteamDllCouldNotBePlacedIsNotBlamedOnDirectX() throws {
        let library = FileSystem.join(tmp, "lib")
        let install = FileSystem.join(library, "steamapps/common/Game")
        mkdir(install)
        let c = makeContext(tmp, ["SteamAppId": "7670", "STEAM_COMPAT_INSTALL_PATH": install,
                                  "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")])
        write(FileSystem.join(LegacyCompat.sourceDir(appSupport: c.appSupportDir), "Steam.dll"), "valve")
        let exe = installGame(in: c)
        chmod(library, 0o555)
        defer { chmod(library, 0o755) }
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c, ops: Ops(stderr: { _ in })), 1)
        XCTAssertFalse(savedGame(c).suggestionPending)
        let log = String(decoding: FileSystem.readBytes(FileSystem.join(c.appSupportDir, "last-run.log")) ?? [],
                         as: UTF8.self)
        XCTAssertTrue(log.contains("gluon: could not place Steam.dll"), log)
    }

    func testALaunchErrorIsInTheLogAndOnStderr() throws {
        let blocker = FileSystem.join(tmp, "not-a-folder")
        write(blocker)
        let c = makeContext(tmp, ["SteamAppId": "7670", "STEAM_COMPAT_DATA_PATH": blocker])
        let exe = installGame(in: c)
        var console: [String] = []
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c,
                                     ops: Ops(stderr: { console.append($0) })), 1)
        let log = String(decoding: FileSystem.readBytes(FileSystem.join(c.appSupportDir, "last-run.log")) ?? [],
                         as: UTF8.self)
        XCTAssertEqual(console.count, 1)
        XCTAssertTrue(console[0].hasPrefix("gluon: "))
        XCTAssertTrue(log.contains(console[0]))
    }

    func testALogThatCannotBeOpenedIsAFatalErrorOnStderr() {
        let c = makeContext(tmp, ["SteamAppId": "7670", "GLUON_LOG_FILE": FileSystem.join(tmp, "missing/dir/log")])
        let exe = installGame(in: c)
        var console: [String] = []
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c,
                                     ops: Ops(stderr: { console.append($0) })), 1)
        XCTAssertEqual(console.count, 1)
    }
}
