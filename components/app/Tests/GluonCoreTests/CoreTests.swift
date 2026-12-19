import XCTest
import GluonKit
@testable import GluonCore

final class CoreTests: XCTestCase {
    func tmp() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-test-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func testVDFAndLibrary() throws {
        let steam = tmp()
        try FileManager.default.createDirectory(at: steam.appendingPathComponent("config"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: steam.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        try """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
          "0" { "name" "gluon_proton" "priority" "75" }
          "42" { "name" "gluon_proton" }
          "43" { "name" "proton_9" }
          "44" { "name" "gluon_proton" }
        } } } } }
        """.write(to: steam.appendingPathComponent("config/config.vdf"), atomically: true, encoding: .utf8)
        try "\"AppState\" { \"appid\" \"42\" \"name\" \"Test Game\" \"LastPlayed\" \"1700000000\" \"SizeOnDisk\" \"1234\" }"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_42.acf"), atomically: true, encoding: .utf8)
        let games = SteamLibrary(steamSupport: steam).games()
        XCTAssertEqual(games.count, 1)   // 43 is another tool, 44 has no manifest
        XCTAssertEqual(games[0].name, "Test Game")
        XCTAssertEqual(games[0].sizeOnDisk, 1234)
        XCTAssertTrue(games[0].isDefault)
    }

    func testLibraryIncludesCompatdataWhenGlobalDefault() throws {
        let fm = FileManager.default
        let steam = tmp()
        try fm.createDirectory(at: steam.appendingPathComponent("config"), withIntermediateDirectories: true)
        try fm.createDirectory(at: steam.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        for id in ["42", "43", "50"] {
            try fm.createDirectory(at: steam.appendingPathComponent("steamapps/compatdata/\(id)/pfx"), withIntermediateDirectories: true)
        }
        try "\"AppState\" { \"appid\" \"42\" \"name\" \"Explicit Gluon\" \"LastPlayed\" \"1700000000\" }"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_42.acf"), atomically: true, encoding: .utf8)
        try "\"AppState\" { \"appid\" \"43\" \"name\" \"Other Tool\" \"LastPlayed\" \"1700000200\" }"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_43.acf"), atomically: true, encoding: .utf8)
        try "\"AppState\" { \"appid\" \"50\" \"name\" \"Default Gluon\" \"LastPlayed\" \"1700000100\" }"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_50.acf"), atomically: true, encoding: .utf8)

        let cfg = steam.appendingPathComponent("config/config.vdf")
        try """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
          "0" { "name" "gluon_proton" "priority" "75" }
          "42" { "name" "gluon_proton" }
          "43" { "name" "proton_9" }
        } } } } }
        """.write(to: cfg, atomically: true, encoding: .utf8)
        let withDefault = SteamLibrary(steamSupport: steam).games()
        XCTAssertEqual(withDefault.map(\.id), ["50", "42"])

        try """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
          "0" { "name" "proton_9" "priority" "75" }
          "42" { "name" "gluon_proton" }
          "43" { "name" "proton_9" }
        } } } } }
        """.write(to: cfg, atomically: true, encoding: .utf8)
        let withoutDefault = SteamLibrary(steamSupport: steam).games()
        XCTAssertEqual(withoutDefault.map(\.id), ["42"])
    }

    /// Steam writes an entry with an empty tool name for a game whose Compatibility tab was opened and left on the
    /// default; the game follows the global default like a game with no entry at all.
    func testLibraryTreatsEmptyToolNameAsDefault() throws {
        let fm = FileManager.default
        let steam = tmp()
        try fm.createDirectory(at: steam.appendingPathComponent("config"), withIntermediateDirectories: true)
        try fm.createDirectory(at: steam.appendingPathComponent("steamapps/compatdata/60/pfx"), withIntermediateDirectories: true)
        try "\"AppState\" { \"appid\" \"60\" \"name\" \"Default Entry\" \"LastPlayed\" \"1700000000\" }"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_60.acf"), atomically: true, encoding: .utf8)
        let cfg = steam.appendingPathComponent("config/config.vdf")

        try """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
          "0" { "name" "gluon_proton" "priority" "75" }
          "60" { "name" "" "config" "" "priority" "250" }
        } } } } }
        """.write(to: cfg, atomically: true, encoding: .utf8)
        XCTAssertEqual(SteamLibrary(steamSupport: steam).games().map(\.id), ["60"])

        try """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
          "60" { "name" "" "config" "" "priority" "250" }
        } } } } }
        """.write(to: cfg, atomically: true, encoding: .utf8)
        XCTAssertEqual(SteamLibrary(steamSupport: steam).games().map(\.id), [], "without the global default it is not Gluon's")
    }

    func testStateRoundTrip() throws {
        let home = tmp(); let p = Paths(home: home)
        XCTAssertTrue(SetupState().defaultForWindowsGames, "a first setup uses Gluon for all Windows games")
        var s = SetupState(); s.setupComplete = true; s.steamMode = .installed; s.defaultForWindowsGames = false
        try s.save(p)
        XCTAssertEqual(SetupState.load(p), s)
        XCTAssertEqual(SetupState.load(Paths(home: tmp())), SetupState())
        var a = GluonSettings(); a.msync = false; try a.save(p)
        XCTAssertFalse(GluonSettings.load(p).msync)
    }

    func testSteamLocatorFakePaths() async throws {
        let dir = tmp(); try FileManager.default.createDirectory(at: dir.appendingPathComponent("Steam.app"), withIntermediateDirectories: true)
        let r = await SteamLocator.locate(home: tmp(), applicationDirs: [dir.path], useSpotlight: false)
        XCTAssertEqual(SteamLocator.found(r).map(\.path), [dir.path + "/Steam.app"])
        XCTAssertEqual(r.count, 2)
    }

    func testGptkFindDownloaded() throws {
        let d = tmp()
        for n in ["Game_Porting_Toolkit_3.0.dmg", "Game_Porting_Toolkit_4.0.dmg", "other.dmg", "notes.txt"] { FileManager.default.createFile(atPath: d.appendingPathComponent(n).path, contents: Data()) }
        XCTAssertEqual(GptkImporter.findDownloaded(in: d)?.lastPathComponent, "Game_Porting_Toolkit_4.0.dmg")
        XCTAssertFalse(GptkImporter(paths: Paths(home: d)).isImported(env: [:]))
    }

    func testProcessRunnerStreamingAndTimeout() async throws {
        final class Lines: @unchecked Sendable { var v: [String] = []; let l = NSLock(); func add(_ s: String) { l.lock(); v.append(s); l.unlock() } }
        let lines = Lines()
        let r = try await ProcessRunner.run("/bin/sh", ["-c", "echo a; echo b >&2; printf c"]) { lines.add($0) }
        XCTAssertTrue(r.ok)
        XCTAssertEqual(Set(lines.v), ["a", "b", "c"])
        let t = try await ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.3)
        XCTAssertTrue(t.timedOut)
        let task = Task { try await ProcessRunner.run("/bin/sleep", ["5"]) }
        try await Task.sleep(nanoseconds: 200_000_000); task.cancel()
        let c = try await task.value
        XCTAssertNotEqual(c.status, 0)
    }

    func testSystemCheck() {
        let sc = SystemCheck(paths: Paths(home: tmp()), useSpotlight: false)
        let macOS = sc.macOS(OperatingSystemVersion(majorVersion: 15, minorVersion: 5, patchVersion: 0))
        XCTAssertEqual(macOS.status, .ok)
        XCTAssertEqual(macOS.detail, "macOS 15.5")
        var big = sc; big.requiredBytes = Int64.max
        XCTAssertEqual(big.space().status, .failed)
    }

    func testRosettaIsRequiredOnlyWhenTheCxRuntimeIsUsed() async {
        var sc = SystemCheck(paths: Paths(home: tmp()), useSpotlight: false)
        let required = await sc.rosetta()
        XCTAssertTrue(required.required)
        sc.rosettaRequired = false
        let optional = await sc.rosetta()
        XCTAssertFalse(optional.required)
    }

    func testQuitReturnsImmediatelyWhenNotRunning() async {
        var asked = false
        let ok = await SteamControl.quit(running: { false }, requestQuit: { asked = true }, requestExitURL: { asked = true })
        XCTAssertTrue(ok)
        XCTAssertFalse(asked)
    }

    func testQuitSucceedsAfterQuitEvent() async {
        var alive = true, events = 0
        let ok = await SteamControl.quit(timeout: 5, retryAfter: 2, pollInterval: 0.01,
                                         running: { alive }, requestQuit: { events += 1; alive = false }, requestExitURL: { events += 100 })
        XCTAssertTrue(ok)
        XCTAssertEqual(events, 1)
    }

    func testQuitFallsBackToExitURLThenTimesOut() async {
        var quits = 0, urls = 0
        let ok = await SteamControl.quit(timeout: 0.5, retryAfter: 0.1, pollInterval: 0.01,
                                         running: { true }, requestQuit: { quits += 1 }, requestExitURL: { urls += 1 })
        XCTAssertFalse(ok)
        XCTAssertEqual(quits, 1)
        XCTAssertEqual(urls, 1)
    }

}
