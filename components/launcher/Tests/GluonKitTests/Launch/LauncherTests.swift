import XCTest
@testable import GluonKit

final class LauncherTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testVerbsAndUsage() {
        let c = makeContext(tmp)
        var out: [String] = []
        let ops = testOps(dryRun: true, stderr: { out.append($0) })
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
        let ops = testOps(dryRun: true, stderr: { _ in })
        let rc = Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: c, ops: ops)
        XCTAssertEqual(rc, 0)
        XCTAssertFalse(FileSystem.exists(prefix))
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "home")))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("rename") && $0.hasSuffix("cd/pfx.new \(prefix)") })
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

    func testTheBridgeIsLookedUpAmongTheVariantsOwn64BitFiles() {
        for variant in WineVariant.allCases {
            let c = makeContext(tmp, variant: variant)
            XCTAssertNil(Launcher.bridge(ctx: c), "no bridge shipped")
            for folder in ["x86_64-windows", "aarch64-windows"] {
                write(FileSystem.join(c.lib, "wine", folder, "gluon_bridge.exe"))
            }
            XCTAssertEqual(Launcher.bridge(ctx: c),
                           FileSystem.join(c.lib, "wine", variant.windows64Folder, "gluon_bridge.exe"))
            try? FileManager.default.removeItem(atPath: FileSystem.join(c.lib, "wine"))
        }
        XCTAssertEqual(WineVariant.cx.windows64Folder, "x86_64-windows")
        XCTAssertEqual(WineVariant.arm64.windows64Folder, "aarch64-windows")
    }

    func testDryRunReportShowsTheRuntimeAndOnlyRelevantKeysInByteOrder() {
        let ctx = Context(root: "/rt", env: [:], variant: .arm64, variantSource: .quirk, gptk: "/g", login: "t")
        let text = DryRunReport(ctx: ctx, env: ["WINEPREFIX": "/p", "HOME": "/h", "GLUON_LOG": "1", "VK_X": "v"],
                                cmd: ["wine", "a b"], actions: ["mkdir -p /p"]).text
        XCTAssertEqual(text, """
            == runtime ==
            arm64 (the game's quirk)
            /rt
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
        var withCwd = DryRunReport(ctx: ctx, env: [:], cmd: [], actions: [])
        withCwd.cwd = "/w"
        withCwd.log = "/l"
        XCTAssertTrue(withCwd.text.contains("== cwd ==\n/w\n== log ==\n/l\n"))
    }

    func testLastRunLogHonorsGluonAppSupport() {
        let sup = FileSystem.join(tmp, "custom-support")
        let c = makeContext(tmp, ["GLUON_APP_SUPPORT": sup])
        var actions: [String] = []
        let ops = testOps(dryRun: true, stderr: { _ in })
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
        try! state.save(appSupport: ctx.appSupportDir, appId: "292030", ops: testOps(stderr: { _ in }))
        return launcher
    }

    func testLoggedRunStartsTheLogWithEveryLauncherNoticeBeforeTheGamesOutput() throws {
        let c = makeContext(tmp, ["SteamAppId": "292030", "GLUON_D3D9": "dxvk"])
        let launcher = installReplacedGame(in: c)
        var console: [String] = []
        let ops = testOps(stderr: { console.append($0) })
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
        let ops = testOps(stderr: { console.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "run", launcher], ctx: c, ops: ops), 0)
        XCTAssertTrue(console.contains { $0.hasPrefix("gluon: exe_replace ") })
        XCTAssertFalse(FileSystem.exists(FileSystem.join(c.appSupportDir, "last-run.log")))
    }

    /// A Wine that records the command line it was given, and Steam's `run` of its missing install script evaluator.
    private func runTheEvaluator(in ctx: Context, fetched: Bool, steamHasIt: Bool = false) throws
        -> (status: Int32, wineArguments: String, console: [String]) {
        let record = FileSystem.join(tmp, "wine-arguments")
        let wine = FileSystem.join(ctx.root, "bin/wine")
        write(wine, "#!/bin/sh\nprintf '%s\\n' \"$*\" > '\(record)'; pwd >> '\(record)'\n")
        chmod(wine, 0o755)
        let legacycompat = FileSystem.join(tmp, "Steam/MacOS/legacycompat")
        let valve = FileSystem.join(legacycompat, "iscriptevaluator.exe")
        if steamHasIt { write(valve) }
        let gluon = FileSystem.join(LegacyCompat.sourceDir(appSupport: ctx.appSupportDir), "iscriptevaluator.exe")
        if fetched { write(gluon) }
        // Steam starts the launcher in its program folder, where `legacycompat` holds only the script it wrote.
        write(FileSystem.join(legacycompat, "evaluatorscript_5.vdf"))
        let previous = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(FileSystem.join(tmp, "Steam/MacOS")))
        defer { _ = FileManager.default.changeCurrentDirectoryPath(previous) }
        var console: [String] = []
        let status = Launcher.main(argv: ["gluon", "run", valve, "legacycompat\\evaluatorscript_5.vdf"], ctx: ctx,
                                   ops: testOps(stderr: { console.append($0) }))
        let arguments = String(decoding: FileSystem.readBytes(record) ?? [], as: UTF8.self)
        return (status, arguments, console)
    }

    func testSteamsMissingInstallScriptEvaluatorRunsGluonsFetchedCopyWithTheScriptSteamNamed() throws {
        let c = makeContext(tmp, ["SteamAppId": "5"])
        let result = try runTheEvaluator(in: c, fetched: true)
        let gluon = FileSystem.join(c.appSupportDir, "legacycompat/iscriptevaluator.exe")
        XCTAssertEqual(result.status, 0)
        let script = FileSystem.windowsPath(of: FileSystem.join(tmp, "Steam/MacOS/legacycompat/evaluatorscript_5.vdf"))
        // Run from Gluon's app-support folder, where `legacycompat\SteamService.exe` is, and told the script's full path.
        XCTAssertTrue(result.wineArguments.hasSuffix("\(gluon) \(script)\n\(c.appSupportDir)\n"), result.wineArguments)
    }

    func testAnEvaluatorThatSteamShipsRunsAsSteamAsked() throws {
        let c = makeContext(tmp, ["SteamAppId": "5"])
        let result = try runTheEvaluator(in: c, fetched: true, steamHasIt: true)
        XCTAssertTrue(result.wineArguments.contains(FileSystem.join(tmp, "Steam/MacOS/legacycompat/iscriptevaluator.exe")),
                      result.wineArguments)
    }

    func testAMissingEvaluatorThatSetupHasNotFetchedIsSaidAndStillAsksWine() throws {
        let c = makeContext(tmp, ["SteamAppId": "5"])
        let result = try runTheEvaluator(in: c, fetched: false)
        XCTAssertTrue(result.console.contains { $0.contains("iscriptevaluator.exe") && $0.contains("setup") },
                      "\(result.console)")
        let valve = FileSystem.join(tmp, "Steam/MacOS/legacycompat/iscriptevaluator.exe")
        XCTAssertTrue(result.wineArguments.contains("\(valve) legacycompat\\evaluatorscript_5.vdf"),
                      "Wine is asked for Steam's file, as named: \(result.wineArguments)")
    }

    func testAGameDoesNotStartWhileGluonAppReplacesItsRuntimeAndReleasesTheRuntimeWhenItEnds() throws {
        let c = makeContext(tmp, ["SteamAppId": "292030"])
        let launcher = installReplacedGame(in: c)
        var console: [String] = []
        let ops = testOps(stderr: { console.append($0) })
        var update: RuntimeLock? = try RuntimeLock(runtime: c.root, mode: .exclusive)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", launcher], ctx: c, ops: ops), 1)
        XCTAssertEqual(console, ["gluon: Gluon.app is installing or removing the cx runtime; start the game again when "
                                 + "it has finished\n"])
        withExtendedLifetime(update) {}
        update = nil
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", launcher], ctx: c, ops: ops), 0)
        XCTAssertNoThrow(try RuntimeLock(runtime: c.root, mode: .exclusive), "the run let go of the runtime")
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
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c, ops: testOps(stderr: { _ in })), 1)
        XCTAssertEqual(savedGame(c).pendingSuggestion, .lowerDirectX(.d3d9))
    }

    func testAFailedRunWithQuirksOffDescribesNoGame() {
        let c = makeContext(tmp, ["SteamAppId": "7670", "GLUON_NO_QUIRKS": "1"])
        let exe = installGame(in: c)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c, ops: testOps(stderr: { _ in })), 1)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(c.appSupportDir, "games")))
    }

    func testAFailedRunWhereSteamDllCouldNotBePlacedIsNotBlamedOnDirectX() throws {
        let library = FileSystem.join(tmp, "lib")
        let install = FileSystem.join(library, "steamapps/common/Game")
        mkdir(install)
        let c = makeContext(tmp, ["SteamAppId": "7670", "STEAM_COMPAT_INSTALL_PATH": install,
                                  "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")])
        write(FileSystem.join(tmp, "cd/pfx", PrefixSlots.bootMarkerName))
        write(FileSystem.join(LegacyCompat.sourceDir(appSupport: c.appSupportDir), "Steam.dll"), "valve")
        let exe = installGame(in: c)
        chmod(library, 0o555)
        defer { chmod(library, 0o755) }
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], ctx: c, ops: testOps(stderr: { _ in })), 1)
        XCTAssertNil(savedGame(c).pendingSuggestion)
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
                                     ops: testOps(stderr: { console.append($0) })), 1)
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
                                     ops: testOps(stderr: { console.append($0) })), 1)
        XCTAssertEqual(console.count, 1)
    }

    // MARK: The runtime

    private var support: String { FileSystem.join(tmp, "support") }
    private func launchEnv(_ extra: [String: String]) -> [String: String] {
        ["HOME": FileSystem.join(tmp, "home"), "GLUON_APP_SUPPORT": support].merging(extra) { _, new in new }
    }

    func testALaunchOnAMissingRuntimeRecordsItForTheGameAndOpensGluonApp() {
        var commands: [[String]] = []
        var console: [String] = []
        let ops = testOps(stderr: { console.append($0) }, runner: { cmd, _, _ in commands.append(cmd); return 0 })
        let rc = Launcher.main(argv: ["gluon", "waitforexitandrun", "/game.exe"],
                               env: launchEnv(["SteamAppId": "312660"]), ops: ops)
        XCTAssertEqual(rc, 1)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "312660").pendingRuntime,
                       RuntimeRequest(variant: .arm64, reason: .variantChosen))
        XCTAssertEqual(commands, [["/usr/bin/open", "-b", GluonApp.bundleIdentifier]])
        XCTAssertEqual(console, [PendingRuntime.message(.init(variant: .arm64, source: .quirk,
                                                              runtime: FileSystem.join(support, "runtimes/arm64"),
                                                              isInstalled: false))])
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "last-run.log")), "nothing was started")
    }

    /// A game whose install holds Direct3D 12 files, as `D3D12Detector` reads them.
    private func installD3D12Game() -> String {
        let exe = FileSystem.join(tmp, "steam/steamapps/common/G/g.exe")
        write(exe)
        write(FileSystem.join(tmp, "steam/steamapps/common/G/Engine/d3d12core.dll"))
        return exe
    }

    func testAGameThatNeedsD3D12OnTheArmDefaultWaitsForCxAndSaysWhy() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        let exe = installD3D12Game()
        var console: [String] = []
        let ops = testOps(stderr: { console.append($0) }, runner: { _, _, _ in 0 })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe, "-dx12"],
                                     env: launchEnv(["SteamAppId": "7"]), ops: ops), 1)
        let state = GameState.load(appSupport: support, appId: "7")
        XCTAssertEqual(state.pendingRuntime, RuntimeRequest(variant: .cx, reason: .needsD3D12))
        XCTAssertEqual(state.requirement, .direct3D12, "Gluon.app learns it from the game's launch argument")
        XCTAssertEqual(console.count, 1)
        XCTAssertTrue(console[0].contains("the cx runtime (chosen by the game's need for Direct3D 12, in place of the "
                                          + "default variant in settings.json) is not installed"), console[0])
    }

    func testAnExplicitArmChoiceKeepsAGameThatNeedsD3D12OnArm() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        let exe = installD3D12Game()
        let ops = testOps(stderr: { _ in }, runner: { _, _, _ in 0 })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe, "-dx12"],
                                     env: launchEnv(["SteamAppId": "7", "GLUON_VARIANT": "arm64"]), ops: ops), 1)
        let state = GameState.load(appSupport: support, appId: "7")
        XCTAssertEqual(state.pendingRuntime, RuntimeRequest(variant: .arm64, reason: .variantChosen))
        XCTAssertEqual(state.requirement, .direct3D12)
    }

    func testDirect3D12FilesAloneKeepTheArmDefault() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        let exe = installD3D12Game()
        let ops = testOps(stderr: { _ in }, runner: { _, _, _ in 0 })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe], env: launchEnv(["SteamAppId": "7"]),
                                     ops: ops), 1)
        let state = GameState.load(appSupport: support, appId: "7")
        XCTAssertEqual(state.pendingRuntime, RuntimeRequest(variant: .arm64, reason: .variantChosen))
        XCTAssertEqual(state.requirement, RuntimeRequirement.none, "the install may also run another Direct3D version")
    }

    func testAGameSetToD3DMetalOnTheArmDefaultWaitsForCxNamingD3DMetal() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        let exe = installD3D12Game()
        var console: [String] = []
        let ops = testOps(stderr: { console.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", exe],
                                     env: launchEnv(["SteamAppId": "7", "GLUON_D3D11": "d3dmetal"]), ops: ops), 1)
        let state = GameState.load(appSupport: support, appId: "7")
        XCTAssertEqual(state.pendingRuntime, RuntimeRequest(variant: .cx, reason: .needsD3DMetal))
        XCTAssertEqual(state.requirement, .d3dMetal)
        XCTAssertTrue(console[0].contains("the game's need for D3DMetal"), console[0])
    }

    func testOnlyTheGameItselfRecordsWhatItRequires() {
        let exe = installD3D12Game()
        let ops = testOps(stderr: { _ in }, runner: { _, _, _ in 0 })
        _ = Launcher.main(argv: ["gluon", "run", exe, "-dx12"], env: launchEnv(["SteamAppId": "7"]), ops: ops)
        XCTAssertNil(GameState.load(appSupport: support, appId: "7").usesD3DMetal, "an installer or tool is no game")
        _ = Launcher.main(argv: ["gluon", "waitforexitandrun", exe, "-dx12"], env: launchEnv(["SteamAppId": "7"]),
                          ops: ops)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7").requirement, .direct3D12)
        _ = Launcher.main(argv: ["gluon", "waitforexitandrun", exe, "-dx11"], env: launchEnv(["SteamAppId": "7"]),
                          ops: ops)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7").requirement, RuntimeRequirement.none,
                       "the launch option decides")
    }

    func testAStartOnTheInstalledRuntimeEndsAnEarlierRequestAndRunsItsWineWithoutRosetta() {
        let runtime = FileSystem.join(support, "runtimes/arm64")
        write(FileSystem.join(runtime, "share/gluon/variant"), "arm64\n")
        let wine = FileSystem.join(runtime, "bin/wine")
        write(wine, "#!/bin/sh\n[ \"$1\" = /tool.exe ]\n")
        chmod(wine, 0o755)
        var state = GameState()
        state.pendingRuntime = RuntimeRequest(variant: .arm64, reason: .variantChosen)
        try! state.save(appSupport: support, appId: "312660", ops: testOps(stderr: { _ in }))
        let rc = Launcher.main(argv: ["gluon", "run", "/tool.exe"], env: launchEnv(["SteamAppId": "312660"]),
                               ops: testOps(stderr: { _ in }))
        XCTAssertEqual(rc, 0, "bin/wine ran directly with the program as its first argument")
        XCTAssertNil(GameState.load(appSupport: support, appId: "312660").pendingRuntime)
    }

    func testARuntimeRootThatIsNoRuntimeStopsTheLaunch() {
        var console: [String] = []
        let rc = Launcher.main(argv: ["gluon", "run", "/x.exe"], env: launchEnv(["GLUON_RUNTIME_ROOT": tmp]),
                               ops: testOps(stderr: { console.append($0) }))
        XCTAssertEqual(rc, 1)
        XCTAssertEqual(console, ["gluon: \(VariantResolver.Failure.notARuntime(tmp))\n"])
    }

    func testPathQueriesNeedNoRuntime() {
        var commands: [[String]] = []
        let ops = testOps(stderr: { _ in }, runner: { cmd, _, _ in commands.append(cmd); return 0 })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getcompatpath", "/x"], env: launchEnv([:]), ops: ops), 0)
        XCTAssertEqual(commands, [])
    }
}
