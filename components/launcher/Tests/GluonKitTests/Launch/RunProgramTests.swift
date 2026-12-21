import XCTest
@testable import GluonKit

/// `gluon runprogram`: Gluon.app opening a program of a game's Windows (ADR 0069).
final class RunProgramTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private var support: String { FileSystem.join(tmp, "support") }
    private var compat: String { FileSystem.join(tmp, "lib/steamapps/compatdata/7") }
    private var install: String { FileSystem.join(tmp, "lib/steamapps/common/Game") }

    private func environment(_ extra: [String: String] = [:]) -> [String: String] {
        var env = ["HOME": FileSystem.join(tmp, "home"), "GLUON_APP_SUPPORT": support]
        env.merge(ProgramRun.environment(appId: "7", compatData: compat, installPath: install)) { _, new in new }
        return env.merging(extra) { _, new in new }
    }

    /// An installed runtime whose Wine records its arguments and environment and whose wineserver notes it was waited on.
    private func installRuntime(_ variant: WineVariant) {
        let runtime = FileSystem.join(support, "runtimes", variant.rawValue)
        write(FileSystem.join(runtime, "share/gluon/variant"), variant.rawValue + "\n")
        let wine = FileSystem.join(runtime, "bin/wine")
        write(wine, "#!/bin/sh\necho \"$@\" > \"\(tmp)/wine-args\"\nenv > \"\(tmp)/wine-env\"\necho program-output\n")
        chmod(wine, 0o755)
        let server = FileSystem.join(runtime, "bin/wineserver")
        write(server, "#!/bin/sh\necho \"$@\" > \"\(tmp)/server-args\"\n")
        chmod(server, 0o755)
    }

    private func saveGame(exe: String = "", variant: WineVariant? = nil) {
        var state = GameState()
        state.exe = exe
        state.variant = variant
        try! state.save(appSupport: support, appId: "7", ops: testOps(stderr: { _ in }))
    }

    private func run(_ argv: [String], env: [String: String]? = nil, dryRun: Bool = false,
                     console: @escaping (String) -> Void = { _ in }) -> Int32 {
        Launcher.main(argv: ["gluon"] + argv, env: env ?? environment(), ops: testOps(dryRun: dryRun, stderr: console))
    }

    private func read(_ path: String) -> String { String(decoding: FileSystem.readBytes(path) ?? [], as: UTF8.self) }

    private var programLog: String { read(ProgramRun.logPath(appSupport: support)) }
    private var wineEnvironment: [String: String] {
        var env: [String: String] = [:]
        for line in read(FileSystem.join(tmp, "wine-env")).split(separator: "\n") {
            guard let at = line.firstIndex(of: "=") else { continue }
            env[String(line[..<at])] = String(line[line.index(after: at)...])
        }
        return env
    }

    func testTheVerbIsKnownAndKeepsALogLikeTheGame() {
        XCTAssertEqual(Verb(rawValue: "runprogram"), .runProgram)
        XCTAssertEqual(ProgramRun.verb, "runprogram")
        XCTAssertTrue(Verb.runProgram.logsAndLocksRuntime)
        XCTAssertTrue(Verb.waitForExitAndRun.logsAndLocksRuntime)
        XCTAssertFalse(Verb.run.logsAndLocksRuntime)
        XCTAssertTrue(launcherUsage.contains("runprogram"))
    }

    func testWinesShellStartsTheHostPathAndTheLauncherWaitsForTheServerWithTheProgramsLog() {
        installRuntime(.cx)
        write(FileSystem.join(support, "games/7.json"), "{}")
        let lnk = FileSystem.join(compat, "pfx/drive_c/Start Menu/Launcher.lnk")
        XCTAssertEqual(run(["runprogram", lnk, "-flag"]), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "start.exe /unix \(lnk) -flag\n")
        XCTAssertEqual(read(FileSystem.join(tmp, "server-args")), "-w\n", "the lock and the log outlive the program")
        XCTAssertTrue(programLog.contains("program-output"), programLog)
        XCTAssertEqual(wineEnvironment["WINEPREFIX"], FileSystem.join(compat, "pfx"))
        XCTAssertEqual(wineEnvironment["STEAM_COMPAT_DATA_PATH"], compat, "host-side, Wine ignores it")
        XCTAssertNil(wineEnvironment["GLUON_GAME_DYLD_INSERT_LIBRARIES"], "no overlay for a program")
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "last-run.log")), "the game's log is untouched")
    }

    /// What tells Windows code and lsteamclient "this process is game 7": the Rockstar launcher read SteamAppId and
    /// started GTA V itself, and lsteamclient registered the launcher's process as the game.
    func testTheProgramRunsWithNoVariableThatNamesTheGameButTheGameDoes() {
        installRuntime(.cx)
        let identity = ["SteamOverlayGameId": "7", "STEAM_COMPAT_APP_ID": "7"]
        XCTAssertEqual(run(["runprogram", "/p/Launcher.lnk"], env: environment(identity)), 0)
        for key in ["SteamAppId", "SteamGameId", "SteamOverlayGameId", "STEAM_COMPAT_APP_ID"] {
            XCTAssertNil(wineEnvironment[key], key)
        }
        XCTAssertEqual(run(["waitforexitandrun", "/g/Game.exe"], env: environment(identity)), 0)
        XCTAssertEqual(wineEnvironment["SteamAppId"], "7", "the game itself still gets its id")
        XCTAssertEqual(wineEnvironment["SteamGameId"], "7")
    }

    func testTheLauncherStillUsesTheAppIdForItsOwnDecisions() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        saveGame(exe: "", variant: .cx)
        installRuntime(.cx)
        XCTAssertEqual(run(["runprogram", "/p/Launcher.lnk"]), 0, "the game's choice of cx, found by its app id")
        XCTAssertEqual(wineEnvironment["WINEPREFIX"], FileSystem.join(compat, "pfx"))
    }

    func testAProgramThatCannotBeStartedEndsTheLaunchWithoutWaitingForTheServer() {
        installRuntime(.cx)
        let wine = FileSystem.join(support, "runtimes/cx/bin/wine")
        write(wine, "#!/bin/sh\nexit 3\n")
        chmod(wine, 0o755)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), ProgramRun.failureStatus)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "server-args")))
    }

    func testOnlyAStartThatFailedGivesTheFailureStatusNotTheServerWait() {
        installRuntime(.cx)
        let server = FileSystem.join(support, "runtimes/cx/bin/wineserver")
        write(server, "#!/bin/sh\nexit 1\n")
        chmod(server, 0o755)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0, "the program opened")
        XCTAssertTrue(programLog.contains("gluon: waiting for the program's end failed"), programLog)
    }

    func testAProgramDoesNotStartWhileGluonAppReplacesTheRuntimeAndHoldsItWhileItRuns() throws {
        installRuntime(.cx)
        var console: [String] = []
        var update: RuntimeLock? = try RuntimeLock(runtime: FileSystem.join(support, "runtimes/cx"), mode: .exclusive)
        XCTAssertEqual(run(["runprogram", "/x.lnk"], console: { console.append($0) }), ProgramRun.failureStatus)
        XCTAssertEqual(console, ["gluon: Gluon.app is installing or removing the cx runtime; start the program again "
                                 + "when it has finished\n"])
        withExtendedLifetime(update) {}
        update = nil
        // The wineserver of the fake runtime checks the lock is held while the launcher waits.
        let probe = FileSystem.join(tmp, "locked")
        let server = FileSystem.join(support, "runtimes/cx/bin/wineserver")
        write(server, "#!/bin/sh\n[ -e \"\(probe)\" ] || echo held > \"\(probe)\"\n")
        chmod(server, 0o755)
        let runtime = FileSystem.join(support, "runtimes/cx")
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        XCTAssertNoThrow(try RuntimeLock(runtime: runtime, mode: .exclusive), "the run let go of the runtime")
    }

    func testAProgramIsNeverTheGamesRecordNorTheGamesExeReplacement() {
        installRuntime(.cx)
        saveGame(exe: "/game/Game.exe")
        var state = GameState.load(appSupport: support, appId: "7")
        state.requirement = .direct3D12
        try! state.save(appSupport: support, appId: "7", ops: testOps(stderr: { _ in }))
        let before = GameState.load(appSupport: support, appId: "7")
        // Quirks of The Witcher 3 replace its launcher by the game: not for a program.
        let env = environment(["SteamAppId": "292030", "SteamGameId": "292030"])
        let launcher = FileSystem.join(tmp, "Witcher3/REDprelauncher.exe")
        write(launcher)
        XCTAssertEqual(run(["runprogram", launcher], env: env), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "start.exe /unix \(launcher)\n")
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7"), before)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "games/292030.json")))
    }

    func testAProgramMissingItsRuntimeStartsNothing() {
        var console: [String] = []
        XCTAssertEqual(run(["runprogram", "/x.lnk"], console: { console.append($0) }), ProgramRun.failureStatus)
        XCTAssertEqual(console.count, 1)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "wine-args")))
        XCTAssertFalse(FileSystem.exists(ProgramRun.logPath(appSupport: support)))
    }

    func testTheDryRunNeedsNoWineAndNamesTheProgramsLog() {
        installRuntime(.cx)
        XCTAssertEqual(run(["runprogram", "/x.lnk"], dryRun: true), 0)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "wine-args")))
    }

    // MARK: The game decides the routing

    /// A game whose install holds Direct3D 12 files: routed to D3DMetal on the runtime that has it.
    private func installD3D12Game() -> String {
        let exe = FileSystem.join(install, "g.exe")
        write(exe)
        write(FileSystem.join(install, "Engine/d3d12core.dll"))
        return exe
    }

    func testAD3D12ProgramPassedAsTheArgumentChangesNothingForAGameThatIsNot() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        installRuntime(.arm64)
        let program = installD3D12Game()
        saveGame(exe: FileSystem.join(tmp, "plain/Plain.exe"))
        XCTAssertEqual(run(["runprogram", program, "-dx12"]), 0, "still on the game's arm64 runtime")
        XCTAssertNil(wineEnvironment["GLUON_D3D11"], "no D3DMetal for a program that looks like a D3D12 title")
        XCTAssertNil(GameState.load(appSupport: support, appId: "7").pendingRuntime)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7").requirement, RuntimeRequirement.none)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "runtimes/cx")), "nothing waited for cx")
    }

    func testTheGamesRecordedProgramDecidesTheBackendsNotTheProgram() {
        installRuntime(.cx)
        let game = installD3D12Game()
        saveGame(exe: game)
        let other = FileSystem.join(tmp, "Other/Launcher.exe")
        write(other)
        XCTAssertEqual(run(["runprogram", other]), 0)
        XCTAssertEqual(wineEnvironment["GLUON_D3D11"], "d3dmetal", "what the game gets")
    }

    // MARK: The game's quirk arguments

    private func runGame(_ args: [String], appId: String = "271590") -> Int32 {
        run(["waitforexitandrun"] + args, env: environment(["SteamAppId": appId, "SteamGameId": appId]))
    }

    func testTheGameStartsWithItsQuirkSwitchOnceWhetherOrNotTheUserPassedIt() {
        installRuntime(.cx)
        XCTAssertEqual(runGame(["/g/PlayGTAV.exe", "-windowed"]), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "/g/PlayGTAV.exe -windowed -nobattleye\n")
        XCTAssertTrue(programLog.isEmpty)
        XCTAssertEqual(runGame(["/g/PlayGTAV.exe", "-nobattleye"]), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "/g/PlayGTAV.exe -nobattleye\n")
    }

    func testAProgramOfTheGamesWindowsGetsNoQuirkSwitch() {
        installRuntime(.cx)
        let env = environment(["SteamAppId": "271590", "SteamGameId": "271590"])
        XCTAssertEqual(run(["runprogram", "/p/Launcher.lnk"], env: env), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "start.exe /unix /p/Launcher.lnk\n")
        XCTAssertEqual(run(["run", "/p/tool.exe"], env: env), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "/p/tool.exe\n")
    }

    func testTheDryRunOfAGameShowsTheSwitchOnceAndNoneWithQuirksOff() {
        installRuntime(.cx)
        let ctx = makeContext(tmp, ["SteamAppId": "271590"])
        var console: [String] = []
        let ops = testOps(dryRun: true, stderr: { console.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", "/g/PlayGTAV.exe"], ctx: ctx, ops: ops), 0)
        XCTAssertEqual(console.filter { $0.contains("quirk arguments -nobattleye") }.count, 1)
    }
}
