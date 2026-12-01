import XCTest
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

    func testParseStep() {
        XCTAssertEqual(SteamInstaller.parseStep("==> 2. Register Gluon in Steam compatibilitytools.d"), .register)
        XCTAssertEqual(SteamInstaller.parseStep("==> 3. Enable Steam Play in Steam.app (reversible)"), .enabler)
        XCTAssertEqual(SteamInstaller.parseStep("==> 4. Make Gluon the Steam Play default"), .setDefault)
        XCTAssertNil(SteamInstaller.parseStep("==> 2b. Register Gluon (Wine 11)"))
        XCTAssertNil(SteamInstaller.parseStep("   Installed: x"))
    }

    func testInstallerArguments() {
        let i = SteamInstaller(runtime: URL(fileURLWithPath: "/rt"), dryRun: true)
        let a = i.arguments(setDefault: true, uninstall: false)
        XCTAssertEqual(a, ["/rt/scripts/install-steam.sh", "--runtime", "/rt", "--yes", "--skip-gptk", "--set-default", "--dry-run"])
        XCTAssertTrue(i.arguments(setDefault: true, uninstall: true).contains("--uninstall-enabler"))
        XCTAssertFalse(i.arguments(setDefault: true, uninstall: true).contains("--set-default"))
    }

    func testStateRoundTrip() throws {
        let home = tmp(); let p = Paths(home: home)
        var s = SetupState(); s.setupComplete = true; s.steamMode = .installed; s.defaultForWindowsGames = true
        try s.save(p)
        XCTAssertEqual(SetupState.load(p), s)
        XCTAssertEqual(SetupState.load(Paths(home: tmp())), SetupState())
        var a = AppSettings(); a.msync = false; try a.save(p)
        XCTAssertFalse(AppSettings.load(p).msync)
    }

    func testAppLocation() {
        XCTAssertTrue(AppLocation.isUnstable(path: "/Volumes/Gluon/Gluon.app"))
        XCTAssertTrue(AppLocation.isUnstable(path: "/private/var/folders/x/AppTranslocation/ABC/d/Gluon.app"))
        XCTAssertFalse(AppLocation.isUnstable(path: "/Applications/Gluon.app"))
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
        XCTAssertFalse(GptkImporter(runtime: d, paths: Paths(home: d)).isImported())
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
        XCTAssertEqual(sc.macOS(OperatingSystemVersion(majorVersion: 12, minorVersion: 0, patchVersion: 0)).status, .failed)
        XCTAssertEqual(sc.macOS(OperatingSystemVersion(majorVersion: 14, minorVersion: 5, patchVersion: 0)).status, .ok)
        var big = sc; big.requiredBytes = Int64.max
        XCTAssertEqual(big.space().status, .failed)
    }

    /// Runs the real install script in dry-run mode against a scratch HOME (never touches Steam).
    func testInstallDryRunAgainstStagedRuntime() async throws {
        let rt = URL(fileURLWithPath: ProcessInfo.processInfo.environment["GLUON_APP_RUNTIME"] ?? "")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: rt.appendingPathComponent("scripts/install-steam.sh").path), "GLUON_APP_RUNTIME not set")
        let home = tmp()
        var steps: [InstallStep] = []
        let inst = SteamInstaller(runtime: rt, dryRun: true)
        let r = try await ProcessRunner.run("/bin/bash", inst.arguments(setDefault: true, uninstall: false), env: ["HOME": home.path]) { l in
            if let s = SteamInstaller.parseStep(l) { steps.append(s) }
        }
        XCTAssertTrue(r.ok, r.output)
        XCTAssertTrue(steps.contains(.register) && steps.contains(.enabler))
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

    func testCompatLauncherRegistersTool() throws {
        let home = tmp(); let rt = tmp(); let p = Paths(home: home)
        let dir = p.steamSupport.appendingPathComponent("compatibilitytools.d")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir.appendingPathComponent("gluon").path, withDestinationPath: "/old")
        XCTAssertTrue(CompatLauncher(runtime: rt, paths: p).registerTool())
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: dir.appendingPathComponent("gluon_proton").path), rt.path)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: dir.appendingPathComponent("gluon").path))
        XCTAssertTrue(SteamLibrary(steamSupport: p.steamSupport).toolLinked())
        XCTAssertTrue(CompatLauncher(runtime: rt, paths: p).registerTool())
    }
}
