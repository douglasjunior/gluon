import XCTest
@testable import GluonKit

/// `gluon runprogram`: Gluon.app opening a program of a game's Windows (ADR 0069).
final class RunProgramTests: XCTestCase {
    var tmp = ""
    override func setUp() {
        tmp = makeTemp()
        makePrefix(.cx)
    }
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

    private var prefix: String { FileSystem.join(compat, "pfx") }

    /// The game's Windows as a start on `variant` leaves it, in place of any other.
    private func makePrefix(_ variant: WineVariant) {
        try? FileManager.default.removeItem(atPath: compat)
        mkdir(FileSystem.join(prefix, "drive_c"))
        write(FileSystem.join(prefix, ".gluon-variant"), variant.rawValue + "\n")
        write(FileSystem.join(prefix, PrefixSlots.bootMarkerName))
    }

    private func saveGame(variant: WineVariant? = nil) {
        var state = GameState()
        state.variant = variant
        try! state.save(appSupport: support, appId: "7", ops: testOps(stderr: { _ in }))
    }

    private func run(_ argv: [String], env: [String: String]? = nil, dryRun: Bool = false,
                     console: @escaping (String) -> Void = { _ in }) -> Int32 {
        let ops = testOps(dryRun: dryRun, stderr: console, runner: { command, environment, _ in
            if command.suffix(2).elementsEqual(["wineboot", "-u"]), let prefix = environment["WINEPREFIX"] {
                let kernel = FileSystem.join(prefix, "drive_c/windows/system32/kernel32.dll")
                if !FileSystem.isFile(kernel) { write(kernel) }
                write(FileSystem.join(self.tmp, "boot-args"), command.suffix(2).joined(separator: " "))
            }
            return 0
        })
        return Launcher.main(argv: ["gluon"] + argv, env: env ?? environment(), ops: ops)
    }

    private func read(_ path: String) -> String { String(decoding: FileSystem.readBytes(path) ?? [], as: UTF8.self) }

    private var programLog: String { read(ProgramRun.logPath(appSupport: support, appId: "7")) }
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
        XCTAssertTrue(Verb.runProgram.keepsLog)
        XCTAssertTrue(Verb.waitForExitAndRun.keepsLog)
        XCTAssertFalse(Verb.run.keepsLog)
        XCTAssertFalse(Verb.runProgram.switchesPrefix)
        XCTAssertTrue(Verb.run.switchesPrefix)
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
        saveGame(variant: .cx)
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
        let runtime = FileSystem.join(support, "runtimes/cx")
        var console: [String] = []
        var update: RuntimeLock? = try RuntimeLock(runtime: runtime, mode: .exclusive)
        XCTAssertEqual(run(["runprogram", "/x.lnk"], console: { console.append($0) }), ProgramRun.failureStatus)
        XCTAssertEqual(console, ["gluon: Gluon.app is installing or removing the cx runtime; start the program again "
                                 + "when it has finished\n"])
        withExtendedLifetime(update) {}
        update = nil
        let probe = FileSystem.join(tmp, "locked")
        let server = FileSystem.join(runtime, "bin/wineserver")
        write(server, "#!/bin/sh\n" + probeRuntimeLock(runtime, into: probe))
        chmod(server, 0o755)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        XCTAssertEqual(read(probe), "75\n", "held while the launcher waits for the program")
        XCTAssertNoThrow(try RuntimeLock(runtime: runtime, mode: .exclusive), "the run let go of the runtime")
    }

    func testRunAndRunInPrefixHoldTheRuntimeWhileWineRuns() throws {
        installRuntime(.cx)
        let runtime = FileSystem.join(support, "runtimes/cx")
        let probe = FileSystem.join(tmp, "locked")
        let wine = FileSystem.join(runtime, "bin/wine")
        write(wine, "#!/bin/sh\n" + probeRuntimeLock(runtime, into: probe))
        chmod(wine, 0o755)
        for verb in ["run", "runinprefix"] {
            var console: [String] = []
            var update: RuntimeLock? = try RuntimeLock(runtime: runtime, mode: .exclusive)
            XCTAssertEqual(run([verb, "/setup.exe"], console: { console.append($0) }), 1, verb)
            XCTAssertFalse(FileSystem.exists(probe), "\(verb) started Wine on a runtime being replaced")
            XCTAssertEqual(console.filter { $0.contains("installing or removing") }.count, 1, verb)
            withExtendedLifetime(update) {}
            update = nil
            XCTAssertEqual(run([verb, "/setup.exe"]), 0, verb)
            XCTAssertEqual(read(probe), "75\n", "\(verb) holds the lock while Wine runs")
            XCTAssertNoThrow(try RuntimeLock(runtime: runtime, mode: .exclusive), "the run let go of the runtime")
            try? FileManager.default.removeItem(atPath: probe)
        }
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "last-run.log")), "the game's log is untouched")
    }

    // MARK: A program never changes which prefix is active

    private func assertRefusedBeforeAnythingMoves(env: [String: String]? = nil, file: StaticString = #filePath,
                                                  line: UInt = #line) {
        let before = FileSystem.isDir(compat) ? snapshot(compat) : []
        var console: [String] = []
        XCTAssertEqual(run(["runprogram", "/x.lnk"], env: env, console: { console.append($0) }),
                       ProgramRun.failureStatus, file: file, line: line)
        XCTAssertEqual(FileSystem.isDir(compat) ? snapshot(compat) : [], before, file: file, line: line)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "wine-args")), "Wine ran", file: file, line: line)
        XCTAssertTrue(console.contains { $0.contains("start the game from Steam") }, "\(console)", file: file,
                      line: line)
    }

    func testAProgramNeverParksAPrefixOfAnotherVariant() {
        installRuntime(.arm64)
        assertRefusedBeforeAnythingMoves(env: environment(["GLUON_VARIANT": "arm64"]))
    }

    func testAProgramNeverCreatesAPrefix() throws {
        installRuntime(.cx)
        try FileManager.default.removeItem(atPath: compat)
        assertRefusedBeforeAnythingMoves()
        XCTAssertFalse(FileSystem.exists(prefix))
        mkdir(compat + "/pfx.cx/drive_c")
        assertRefusedBeforeAnythingMoves()
    }

    func testAProgramBootsAnUnmarkedActivePrefixInPlace() throws {
        installRuntime(.cx)
        let marker = FileSystem.join(prefix, PrefixSlots.bootMarkerName)
        try FileManager.default.removeItem(atPath: marker)
        let kernel = FileSystem.join(prefix, "drive_c/windows/system32/kernel32.dll")
        write(kernel, "existing kernel")
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        XCTAssertTrue(FileSystem.isFile(marker))
        XCTAssertEqual(read(kernel), "existing kernel")
        XCTAssertEqual(read(FileSystem.join(tmp, "boot-args")), "wineboot -u")
        XCTAssertFalse(FileSystem.entryExists(prefix + ".cx"))
    }

    func testAProgramWithNoGameDataFolderStartsNoWine() {
        installRuntime(.cx)
        var env = environment()
        env["STEAM_COMPAT_DATA_PATH"] = nil
        assertRefusedBeforeAnythingMoves(env: env)
    }

    func testAProgramIsNeverTheGamesRecordNorTheGamesExeReplacement() {
        installRuntime(.cx)
        saveGame()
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
        XCTAssertFalse(FileSystem.exists(ProgramRun.logPath(appSupport: support, appId: "7")))
    }

    func testTheDryRunNeedsNoWineAndNamesTheProgramsLog() {
        installRuntime(.cx)
        let report = capturingStdout { XCTAssertEqual(run(["runprogram", "/x.lnk"], dryRun: true), 0) }
        XCTAssertTrue(report.contains("== log ==\n\(FileSystem.join(support, "last-program-7.log"))\n"), report)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "wine-args")))
    }

    func testEachGameKeepsItsOwnProgramLog() {
        installRuntime(.cx)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        let other = FileSystem.join(tmp, "lib/steamapps/compatdata/8")
        mkdir(FileSystem.join(other, "pfx/drive_c"))
        write(FileSystem.join(other, "pfx", PrefixSlots.bootMarkerName))
        let env = environment(["SteamAppId": "8", "SteamGameId": "8", "STEAM_COMPAT_DATA_PATH": other])
        let first = programLog
        XCTAssertEqual(run(["runprogram", "/y.lnk"], env: env), 0)
        XCTAssertEqual(programLog, first, "the other game's program writes its own file")
        XCTAssertTrue(FileSystem.exists(FileSystem.join(support, "last-program-8.log")))
    }

    func testAProgramWithNoAppIdIsRefused() {
        installRuntime(.cx)
        for id in ["", "../7"] {
            var console: [String] = []
            let env = environment(["SteamAppId": id, "SteamGameId": id])
            XCTAssertEqual(run(["runprogram", "/x.lnk"], env: env, console: { console.append($0) }),
                           ProgramRun.failureStatus)
            XCTAssertTrue(console.contains { $0.contains("app id") }, "\(console)")
        }
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "wine-args")))
    }

    func testAGameStartRecordsWhatItDecidedAndOtherRunsDoNot() {
        let exe = installD3D12Game()
        installRuntime(.cx)
        func record() -> [String] {
            let game = GameState.load(appSupport: support, appId: "7")
            return [game.requirement.rawValue, "\(game.usesD3DMetal as Any)"]
        }
        XCTAssertEqual(run(["waitforexitandrun", exe, "-DX12", "-windowed"]), 0)
        XCTAssertEqual(record(), ["direct3D12", "Optional(true)"])
        XCTAssertEqual(run(["run", exe, "-dx11"]), 0)
        XCTAssertEqual(record(), ["direct3D12", "Optional(true)"], "no game start")
        XCTAssertEqual(run(["waitforexitandrun", exe, "-dx11"]), 0)
        XCTAssertEqual(record(), ["none", "Optional(false)"])
    }

    func testAGameStartRecordsTheRuntimeItsLaunchOptionsChose() {
        let exe = installD3D12Game()
        installRuntime(.cx)
        installRuntime(.arm64)
        func recorded(_ options: [String: String], appId: String = "7") -> WineVariant? {
            let env = environment(options.merging(["SteamAppId": appId, "SteamGameId": appId]) { _, new in new })
            XCTAssertEqual(run(["waitforexitandrun", exe], env: env), 0)
            return GameState.load(appSupport: support, appId: appId).launchOptionsVariant
        }
        XCTAssertNil(recorded([:]))
        XCTAssertEqual(recorded(["GLUON_VARIANT": "arm64"]), .arm64)
        XCTAssertNil(recorded([:]), "the options are gone")
        XCTAssertEqual(recorded(["GLUON_NO_QUIRKS": "1"], appId: "271590"), .cx)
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
        makePrefix(.arm64)
        let program = installD3D12Game()
        saveGame()
        XCTAssertEqual(run(["runprogram", program, "-dx12"]), 0, "still on the game's arm64 runtime")
        XCTAssertNil(wineEnvironment["GLUON_D3D11"], "no D3DMetal for a program that looks like a D3D12 title")
        XCTAssertNil(GameState.load(appSupport: support, appId: "7").pendingRuntime)
        XCTAssertNil(GameState.load(appSupport: support, appId: "7").usesD3DMetal)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "runtimes/cx")), "nothing waited for cx")
    }

    func testTheGamesStartDecidesTheBackendsNotTheProgram() {
        installRuntime(.cx)
        XCTAssertEqual(run(["waitforexitandrun", installD3D12Game()]), 0)
        let other = FileSystem.join(tmp, "Other/Launcher.exe")
        write(other)
        XCTAssertEqual(run(["runprogram", other]), 0)
        XCTAssertEqual(wineEnvironment["GLUON_D3D11"], "d3dmetal", "what the game gets")
    }

    /// A game Steam starts with `switches`, on a runtime of each variant, with arm64 the default.
    private func startGame(_ switches: [String], exe: String, defaultVariant: WineVariant = .arm64) {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "\#(defaultVariant.rawValue)"}"#)
        installRuntime(.cx)
        installRuntime(.arm64)
        XCTAssertEqual(run(["waitforexitandrun", exe] + switches), 0)
    }

    func testAGameThatIsD3D12ByItsLaunchArgumentRoutesItsProgramsTheSameWay() {
        let exe = FileSystem.join(install, "g.exe")
        write(exe)
        startGame(["-dx12"], exe: exe)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0, "the game's prefix, which is cx's")
        XCTAssertEqual(wineEnvironment["GLUON_D3D11"], "d3dmetal", "what the game gets")
    }

    func testAGameThatIsD3D11ByItsLaunchArgumentRoutesItsProgramsTheSameWay() {
        startGame(["-dx11"], exe: installD3D12Game(), defaultVariant: .cx)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        XCTAssertNil(wineEnvironment["GLUON_D3D11"], "the install's Direct3D 12 files do not decide")
    }

    // MARK: Gluon.app and the launcher decide from the same record

    /// The runtime Gluon.app's Home takes the game to run on.
    private func homeRuntime(appId: String = "7") -> WineVariant {
        VariantResolver.effective(appId: appId, game: GameState.load(appSupport: support, appId: appId),
                                  settings: GluonSettings.load(appSupport: support), macOS: testMacOS)
    }

    func testAGameSetToD3DMetalByItsLaunchOptionsOpensItsProgramsAsHomeExpects() {
        let exe = FileSystem.join(install, "g.exe")
        write(exe)
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        installRuntime(.cx)
        installRuntime(.arm64)
        XCTAssertEqual(run(["waitforexitandrun", exe], env: environment(["GLUON_D3D11": "d3dmetal"])), 0)
        XCTAssertEqual(homeRuntime(), .cx)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0, "the launcher takes the runtime Home took")
        XCTAssertEqual(wineEnvironment["GLUON_D3D11"], "d3dmetal", "what the game got")
    }

    func testAProgramIsNotRoutedToD3DMetalWhenTheGamesLaunchOptionsKeptItOff() {
        let exe = installD3D12Game()
        installRuntime(.cx)
        XCTAssertEqual(run(["waitforexitandrun", exe], env: environment(["GLUON_D3D11": "dxmt"])), 0)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        XCTAssertNil(wineEnvironment["GLUON_D3D11"])
    }

    func testAQuirkGameNeverStartedIsTakenForD3DMetalByHomeAndTheLauncher() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        installRuntime(.cx)
        installRuntime(.arm64)
        XCTAssertEqual(homeRuntime(appId: "292030"), .cx)
        let env = environment(["SteamAppId": "292030", "SteamGameId": "292030"])
        XCTAssertEqual(run(["runprogram", "/x.lnk"], env: env), 0)
    }

    // MARK: A game file as Gluon 0.3.5 wrote it

    /// The file as v0.3.5's `GameState` encodes it.
    private func writeReleasedGameFile(requirement: String) {
        write(FileSystem.join(support, "games/7.json"), """
            {
              "directX" : [
                12
              ],
              "dismissedSuggestions" : [

              ],
              "exe" : "/games/Game.exe",
              "exeMtime" : 1700000000,
              "requirement" : "\(requirement)",
              "useLowerDirectX" : false
            }
            """)
    }

    func testAReleasedGameFilesRequirementStillDecidesBeforeTheNextStart() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        for requirement in ["direct3D12", "d3dMetal"] {
            installRuntime(.cx)
            installRuntime(.arm64)
            writeReleasedGameFile(requirement: requirement)
            XCTAssertEqual(homeRuntime(), .cx, requirement)
            XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0, requirement)
            XCTAssertEqual(wineEnvironment["GLUON_D3D11"], "d3dmetal", requirement)
            XCTAssertEqual(runtimeOfRun(FileSystem.join(tmp, "Steam/legacycompat/iscriptevaluator.exe")), "cx",
                           requirement)
        }
    }

    func testAReleasedGameFileThatRequiresNothingKeepsTheDefault() {
        write(FileSystem.join(support, "settings.json"), #"{"defaultVariant": "arm64"}"#)
        installRuntime(.arm64)
        makePrefix(.arm64)
        writeReleasedGameFile(requirement: "none")
        XCTAssertEqual(homeRuntime(), .arm64)
        XCTAssertEqual(run(["runprogram", "/x.lnk"]), 0)
        XCTAssertNil(wineEnvironment["GLUON_D3D11"])
    }

    // MARK: Steam's install script evaluator is the game's

    /// The variant of the runtime a `run` of `program` reached.
    private func runtimeOfRun(_ program: String) -> String {
        for variant in WineVariant.allCases {
            let wine = FileSystem.join(support, "runtimes", variant.rawValue, "bin/wine")
            write(wine, "#!/bin/sh\necho \(variant.rawValue) > \"\(tmp)/ran\"\n")
            chmod(wine, 0o755)
        }
        XCTAssertEqual(run(["run", program, "legacycompat\\evaluatorscript_7.vdf"]), 0)
        return read(FileSystem.join(tmp, "ran")).trimmingCharacters(in: .newlines)
    }

    func testTheEvaluatorRunsOnTheRuntimeTheGameRequiresButAnotherToolDecidesForItself() {
        let exe = FileSystem.join(install, "g.exe")
        write(exe)
        startGame(["-dx12"], exe: exe)
        XCTAssertEqual(runtimeOfRun(FileSystem.join(tmp, "Steam/legacycompat/iscriptevaluator.exe")), "cx")
        XCTAssertEqual(runtimeOfRun(FileSystem.join(tmp, "tool.exe")), "arm64")
    }

    // MARK: The game's quirk arguments

    private func runGame(_ args: [String], appId: String = "271590") -> Int32 {
        run(["waitforexitandrun"] + args, env: environment(["SteamAppId": appId, "SteamGameId": appId]))
    }

    func testTheGameStartsWithItsQuirkSwitchOnceWhetherOrNotTheUserPassedIt() {
        installRuntime(.arm64)
        XCTAssertEqual(runGame(["/g/PlayGTAV.exe", "-windowed"]), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "/g/PlayGTAV.exe -windowed -nobattleye\n")
        XCTAssertTrue(programLog.isEmpty)
        XCTAssertEqual(runGame(["/g/PlayGTAV.exe", "-nobattleye"]), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "/g/PlayGTAV.exe -nobattleye\n")
    }

    func testAProgramOfTheGamesWindowsGetsNoQuirkSwitch() {
        installRuntime(.arm64)
        makePrefix(.arm64)
        let env = environment(["SteamAppId": "271590", "SteamGameId": "271590"])
        XCTAssertEqual(run(["runprogram", "/p/Launcher.lnk"], env: env), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "start.exe /unix /p/Launcher.lnk\n")
        XCTAssertEqual(run(["run", "/p/tool.exe"], env: env), 0)
        XCTAssertEqual(read(FileSystem.join(tmp, "wine-args")), "/p/tool.exe\n")
    }

    func testTheDryRunOfAGameShowsTheSwitchOnceAndNoneWithQuirksOff() {
        installRuntime(.arm64)
        for (quirksOff, expected) in [("0", 1), ("1", 0)] {
            let ctx = makeContext(tmp, ["SteamAppId": "271590", "GLUON_NO_QUIRKS": quirksOff], variant: .arm64)
            let report = capturingStdout {
                XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", "/g/PlayGTAV.exe"], ctx: ctx,
                                             ops: testOps(dryRun: true, stderr: { _ in })), 0)
            }
            let command = report.components(separatedBy: "== cwd ==")[0].split(separator: "\n")
            XCTAssertTrue(command.contains("/g/PlayGTAV.exe"), report)
            XCTAssertEqual(command.filter { $0 == "-nobattleye" }.count, expected, "GLUON_NO_QUIRKS=\(quirksOff)")
        }
    }
}
