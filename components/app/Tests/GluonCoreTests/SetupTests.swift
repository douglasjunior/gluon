import XCTest
import GluonKit
@testable import GluonCore

/// SteamSetup / SetupFlow / GptkImporter / SetupCLI against temp dirs and a fake Steam.app (nothing real is touched).
final class SetupTests: XCTestCase {
    let fm = FileManager.default
    func tmp() -> URL {
        let u = fm.temporaryDirectory.appendingPathComponent("gluon-setup-" + UUID().uuidString)
        try! fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u.resolvingSymlinksInPath()
    }
    func write(_ s: String, _ u: URL) throws {
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s.write(to: u, atomically: true, encoding: .utf8)
    }

    struct Env { var home: URL; var runtime: URL; var app: URL; var paths: Paths; var signed: Box }
    final class Box {
        var signed: [String] = []
        var running = false
        var opened: [(String, [String: String])] = []
        var legacyCompatFetches = 0
        var legacyCompatFailure: Error?
    }

    /// Fake runtime (gluon, enabler, signatures) and fake Steam.app (Info.plist).
    func makeEnv() throws -> (Env, SteamSetup) {
        let home = tmp(), rt = tmp(), app = tmp().appendingPathComponent("Steam.app")
        try write("#!/bin/sh\n", rt.appendingPathComponent("gluon"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rt.appendingPathComponent("gluon").path)
        try write("enabler", rt.appendingPathComponent("lib/libgluon_enabler.dylib"))
        try write("{}", rt.appendingPathComponent("share/gluon/anchors/a.json"))
        try write("x", rt.appendingPathComponent("share/gluon/anchors/ignored.txt"))
        let plist = ["CFBundleName": "Steam"] as NSDictionary
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        let paths = Paths(home: home)
        var s = SteamSetup(runtime: rt, paths: paths, steamApp: app.path)
        let box = Box()
        s.codesign = { box.signed.append($0) }
        s.steamRunning = { box.running }
        s.openApp = { a, e in box.opened.append((a, e)); return true }
        s.hardenedRuntime = { _ in false }
        s.fetchLegacyCompat = { _ in
            box.legacyCompatFetches += 1
            if let failure = box.legacyCompatFailure { throw failure }
            return .fetched
        }
        return (Env(home: home, runtime: rt, app: app, paths: paths, signed: box), s)
    }

    func config(_ paths: Paths, _ body: String) throws -> URL {
        let cfg = paths.steamSupport.appendingPathComponent("config/config.vdf")
        try write("\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n\(body)\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n", cfg)
        return cfg
    }
    let gameEntry = "\t\t\t\t\t\"42\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"gluon_proton\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"250\"\n\t\t\t\t\t}\n"

    // MARK: steps
    func testRegisterToolReplacesStaleLink() throws {
        let (e, s) = try makeEnv()
        let dir = s.toolsDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("gluon_proton").path, withDestinationPath: "/stale")
        try s.registerTool()
        XCTAssertEqual(dir.appendingPathComponent("gluon_proton").symlinkDestination, e.runtime.path)
        try s.registerTool()   // idempotent
        XCTAssertEqual(dir.appendingPathComponent("gluon_proton").symlinkDestination, e.runtime.path)
        XCTAssertTrue(SteamLibrary(steamSupport: e.paths.steamSupport).toolLinked())
    }

    func testRegisterWine11AndRemoveLinks() throws {
        let (_, base) = try makeEnv()
        var s = base
        let w11 = tmp(); s.wine11Runtime = w11
        try s.registerWine11Tool()
        XCTAssertEqual(s.link("gluon_proton_wine11").symlinkDestination, w11.path)
        try s.registerTool()
        try s.removeToolLinks(["gluon_proton_wine11"])
        XCTAssertFalse(s.link("gluon_proton_wine11").entryExists)
        XCTAssertTrue(s.link("gluon_proton").isSymlink)
    }

    func testEnablerInstallAndUninstallRoundTrip() async throws {
        let (e, s) = try makeEnv()
        let plist = e.app.appendingPathComponent("Contents/Info.plist")
        let original = try Data(contentsOf: plist)
        try await s.installEnabler()
        XCTAssertEqual(e.signed.signed, [e.app.path])
        XCTAssertEqual(try String(contentsOf: s.enablerDestination), "enabler")
        let d = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), options: [], format: nil) as! [String: Any]
        XCTAssertEqual((d["LSEnvironment"] as! [String: String])["DYLD_INSERT_LIBRARIES"], s.enablerDestination.path)
        XCTAssertEqual(d["CFBundleName"] as? String, "Steam")
        XCTAssertEqual(try Data(contentsOf: s.plistBackup), original)
        XCTAssertTrue(SteamSetup(runtime: e.runtime, paths: e.paths).anchorsDestination.appendingPathComponent("a.json").isRegularFile)
        XCTAssertFalse(SteamSetup(runtime: e.runtime, paths: e.paths).anchorsDestination.appendingPathComponent("ignored.txt").entryExists)
        // Installing twice keeps the first backup (the pristine plist).
        try await s.installEnabler()
        XCTAssertEqual(try Data(contentsOf: s.plistBackup), original)
        try await s.uninstallEnabler()
        XCTAssertEqual(try Data(contentsOf: plist), original)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertEqual(e.signed.signed.count, 3)
    }

    func testSteamSelfUpdateRefreshesPlistBackup() async throws {
        let (_, s) = try makeEnv()
        try await s.installEnabler()
        // Steam updates itself: a new, pristine Info.plist replaces the injected one.
        var root = try PropertyListSerialization.propertyList(from: Data(contentsOf: s.plist), options: [], format: nil) as! [String: Any]
        root.removeValue(forKey: "LSEnvironment"); root["CFBundleVersion"] = "updated"
        let updated = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        try updated.write(to: s.plist)
        try await s.installEnabler()
        XCTAssertEqual(try Data(contentsOf: s.plistBackup), updated)
        try await s.uninstallEnabler()
        XCTAssertEqual(try Data(contentsOf: s.plist), updated)
    }

    func testUninstallWithoutBackupClearsInjectedVariable() async throws {
        let (_, s) = try makeEnv()
        try await s.installEnabler()
        try fm.removeItem(at: s.plistBackup)
        try await s.uninstallEnabler()
        let d = try PropertyListSerialization.propertyList(from: Data(contentsOf: s.plist), options: [], format: nil) as! [String: Any]
        XCTAssertNil((d["LSEnvironment"] as? [String: Any])?["DYLD_INSERT_LIBRARIES"])
    }

    func testMappingBacksUpAndSetsDefault() throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        guard case .changed(let backup, let changes) = try s.applyMapping() else { return XCTFail() }
        XCTAssertNotNil(backup)
        XCTAssertEqual(changes, ["app 0: (new) -> gluon_proton priority 75"])
        let text = try String(contentsOf: cfg)
        XCTAssertTrue(text.contains("\"42\"") && text.contains("\"0\""), "the per-game choice stays")
        XCTAssertEqual(try s.applyMapping(), .unchanged)
        XCTAssertEqual(SteamLibrary(steamSupport: e.paths.steamSupport).games().isEmpty, true)  // no manifests
    }

    func testMappingSkippedWhileSteamRunningOrWithoutConfig() throws {
        let (e, s) = try makeEnv()
        XCTAssertEqual(try s.applyMapping(), .skippedNoConfig)
        let cfg = try config(e.paths, gameEntry)
        let before = try String(contentsOf: cfg)
        e.signed.running = true
        XCTAssertEqual(try s.applyMapping(), .skippedSteamRunning)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testClearMappingBlanksGluonTools() throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        _ = try s.clearMapping()
        XCTAssertFalse(try String(contentsOf: cfg).contains("gluon_proton"))
    }

    func testSetGlobalDefaultOnThenOffKeepsPerGameChoices() throws {
        let (e, s) = try makeEnv()
        let own = gameEntry
        let cfg = try config(e.paths, own)
        guard case .changed(let backup, let on) = try s.setGlobalDefault(true) else { return XCTFail() }
        XCTAssertNotNil(backup); XCTAssertEqual(on, ["app 0: (new) -> gluon_proton priority 75"])
        XCTAssertEqual(try s.setGlobalDefault(true), .unchanged)
        guard case .changed(_, let off) = try s.setGlobalDefault(false) else { return XCTFail() }
        XCTAssertEqual(off, ["app 0: gluon_proton -> (removed)"])
        let text = try String(contentsOf: cfg)
        XCTAssertFalse(text.contains("\"0\""))
        XCTAssertTrue(text.contains("\"42\"") && text.contains("\"gluon_proton\""), "the per-game choice stays")
        XCTAssertEqual(try s.setGlobalDefault(false), .unchanged)
    }

    func testSetGlobalDefaultOffLeavesAnotherToolsDefault() throws {
        let (e, s) = try makeEnv()
        let other = "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"proton_9\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n"
        let cfg = try config(e.paths, other + gameEntry)
        let before = try String(contentsOf: cfg)
        XCTAssertEqual(try s.setGlobalDefault(false), .unchanged)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testSetGlobalDefaultSkippedWhileSteamRunningOrWithoutConfig() throws {
        let (e, s) = try makeEnv()
        XCTAssertEqual(try s.setGlobalDefault(false), .skippedNoConfig)
        let cfg = try config(e.paths, gameEntry)
        let before = try String(contentsOf: cfg)
        e.signed.running = true
        XCTAssertEqual(try s.setGlobalDefault(true), .skippedSteamRunning)
        XCTAssertEqual(try s.setGlobalDefault(false), .skippedSteamRunning)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testGlobalDefaultIsGluonReadsConfigVdf() throws {
        let (e, s) = try makeEnv()
        let lib = SteamLibrary(steamSupport: e.paths.steamSupport)
        XCTAssertNil(lib.globalDefaultIsGluon(), "no config.vdf yet")
        _ = try config(e.paths, gameEntry)
        XCTAssertEqual(lib.globalDefaultIsGluon(), false, "a per-game choice is not the global default")
        _ = try s.setGlobalDefault(true)
        XCTAssertEqual(lib.globalDefaultIsGluon(), true)
        _ = try s.setGlobalDefault(false)
        XCTAssertEqual(lib.globalDefaultIsGluon(), false)
        let other = "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"proton_9\"\n\t\t\t\t\t}\n"
        _ = try config(e.paths, other)
        XCTAssertEqual(lib.globalDefaultIsGluon(), false, "another tool's default")
    }

    // MARK: compat launch mode
    func testCanTryOutFollowsTheHardenedRuntimeFlag() async throws {
        var (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        let before = try String(contentsOf: cfg)
        var asked: [String] = []
        s.hardenedRuntime = { asked.append($0); return false }
        let ok = await s.canTryOut()
        XCTAssertTrue(ok); XCTAssertEqual(asked, [e.app.path])
        s.hardenedRuntime = { _ in true }
        let stock = await s.canTryOut()
        XCTAssertFalse(stock)
        // a stock Steam.app is never launched "without the enabler": nothing is registered, mapped or opened
        let r = await s.launchCompat(setDefault: true)
        XCTAssertFalse(r.launched)
        XCTAssertTrue(e.signed.opened.isEmpty)
        XCTAssertFalse(s.link("gluon_proton").entryExists)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testLaunchCompatRegistersMapsAndOpens() async throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        let r = await s.launchCompat(setDefault: true)
        XCTAssertTrue(r.launched)
        if case .changed = r.mapping {} else { XCTFail("\(r.mapping)") }
        XCTAssertTrue(try String(contentsOf: cfg).contains("\"0\""))
        XCTAssertEqual(s.link("gluon_proton").symlinkDestination, e.runtime.path)
        XCTAssertEqual(e.signed.opened.count, 1)
        XCTAssertEqual(e.signed.opened[0].1["DYLD_INSERT_LIBRARIES"], s.enablerSource.path)
        XCTAssertTrue(e.signed.signed.isEmpty, "compat mode never re-signs Steam.app")
        XCTAssertFalse(s.enablerDestination.entryExists)
    }

    func testLaunchCompatWithoutDefaultLeavesConfigAndSkipsWhenRunning() async throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        let before = try String(contentsOf: cfg)
        let plain = await s.launchCompat(setDefault: false)
        XCTAssertEqual(plain.mapping, .unchanged)
        XCTAssertEqual(try String(contentsOf: cfg), before)
        e.signed.running = true
        let r = await s.launchCompat(setDefault: true)
        XCTAssertEqual(r.mapping, .skippedSteamRunning)
        XCTAssertTrue(r.launched)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testLaunchCompatKeepsSteamClosedWhenRegisteringFails() async throws {
        let (e, s) = try makeEnv()
        // A file where compatibilitytools.d should be makes registering the tool fail.
        try fm.createDirectory(at: s.toolsDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write("not a folder", s.toolsDir)
        let r = await s.launchCompat(setDefault: false)
        XCTAssertFalse(r.launched)
        XCTAssertNotNil(r.failure)
        XCTAssertTrue(e.signed.opened.isEmpty)
    }

    func testLaunchCompatDryRunAndMissingEnabler() async throws {
        let (e, base) = try makeEnv()
        var s = base; s.dryRun = true
        let r = await s.launchCompat(setDefault: true)
        XCTAssertTrue(r.launched); XCTAssertTrue(e.signed.opened.isEmpty)
        XCTAssertFalse(s.link("gluon_proton").entryExists)
        try fm.removeItem(at: s.enablerSource)
        s.dryRun = false
        let again = await s.launchCompat(setDefault: true)
        XCTAssertFalse(again.launched)
    }

    // MARK: flows
    func testInstallFlowStepsAndLog() async throws {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, gameEntry)
        var steps: [InstallStep] = [], out: [String] = []
        try await SetupFlow(s).install(skipGptk: true, setDefault: true, onStep: { steps.append($0) }, onLine: { out.append($0) })
        XCTAssertEqual(steps, [.legacyCompat, .register, .enabler, .setDefault])
        XCTAssertEqual(e.signed.legacyCompatFetches, 1)
        XCTAssertTrue(out.contains { $0.hasPrefix("==> Registering Gluon") })
        XCTAssertTrue(s.link("gluon_proton").isSymlink)
        XCTAssertTrue(s.enablerDestination.isRegularFile)
        XCTAssertTrue(try String(contentsOf: SteamSetup(runtime: e.runtime, paths: e.paths).configFile).contains("\"0\""))
    }

    func testInstallFlowDryRunChangesNothing() async throws {
        let (e, base) = try makeEnv()
        var s = base; s.dryRun = true
        var out: [String] = []
        try await SetupFlow(s).install(withWine11: true, setDefault: true, onLine: { out.append($0) })
        // A dry run walks every step and says what it would do, asking nothing.
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would link \(s.link("gluon_proton").path)") })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would change \(s.steamApp)") })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would download Valve's compatibility files") })
        XCTAssertEqual(e.signed.legacyCompatFetches, 0)
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would edit \(s.configFile.path)") })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertFalse(s.plistBackup.entryExists)
        XCTAssertTrue(e.signed.signed.isEmpty)
    }

    func testInstallFlowDeclinedAndSteamRunning() async throws {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, gameEntry)
        var out: [String] = []
        try await SetupFlow(s, autoYes: false, confirm: { _ in false }).install(skipGptk: true, setDefault: true, onLine: { out.append($0) })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertTrue(out.contains { $0.hasPrefix("   Skipped: change \(s.steamApp)") })
        e.signed.running = true
        out = []
        try await SetupFlow(s).install(skipGptk: true, setDefault: true, onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.contains("Steam is running; quit it") })
    }

    func testInstallGoesOnWhenValvesFilesCannotBeFetched() async throws {
        let (e, s) = try makeEnv()
        e.signed.legacyCompatFailure = SetupError("could not download steam_client_ubuntu12 from Valve: offline")
        var out: [String] = []
        try await SetupFlow(s).install(skipGptk: true, onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.contains("Could not get them: could not download") })
        XCTAssertTrue(s.link("gluon_proton").isSymlink)
        XCTAssertTrue(s.enablerDestination.isRegularFile)
    }

    func testFetchingValvesFilesAloneReportsItsFailure() async throws {
        let (e, s) = try makeEnv()
        try await SetupFlow(s).fetchLegacyCompat()
        XCTAssertEqual(e.signed.legacyCompatFetches, 1)
        e.signed.legacyCompatFailure = SetupError("offline")
        do { try await SetupFlow(s).fetchLegacyCompat(); XCTFail() } catch { XCTAssertEqual("\(error)", "offline") }
    }

    func testInstallRequiresBuiltRuntime() async throws {
        let (_, s) = try makeEnv()
        var bad = s; bad.runtime = tmp()
        do { try await SetupFlow(bad).install(skipGptk: true); XCTFail() } catch { XCTAssertTrue("\(error)".contains("no Gluon runtime")) }
    }

    func testWine11OptionalLink() async throws {
        let (_, base) = try makeEnv()
        var s = base; let w11 = tmp(); s.wine11Runtime = w11
        var out: [String] = []
        try await SetupFlow(s).install(skipGptk: true, withWine11: true, onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.contains("Wine 11 runtime is not built") })   // no gluon binary there yet
        try write("#!/bin/sh\n", w11.appendingPathComponent("gluon"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: w11.appendingPathComponent("gluon").path)
        try await SetupFlow(s).install(skipGptk: true, withWine11: true)
        XCTAssertEqual(s.link("gluon_proton_wine11").symlinkDestination, w11.path)
        try await SetupFlow(s).uninstallWine11()
        XCTAssertFalse(s.link("gluon_proton_wine11").entryExists)
        XCTAssertTrue(s.link("gluon_proton").entryExists)
    }

    func testUninstallRemovesTheValveFilesGluonPlacedInSteamLibraries() async throws {
        let (e, s) = try makeEnv()
        let library = tmp(), foreign = tmp().appendingPathComponent("Steam.dll")
        let placed = library.appendingPathComponent("Steam.dll")
        let edited = tmp().appendingPathComponent("Steam.dll")
        try write("valve", placed)
        try write("not ours", foreign)
        try write("the user's own", edited)
        let valve = Hashing.sha256Hex(Data("valve".utf8))
        try write("\(valve)\t\(placed.path)\n\(valve)\t\(edited.path)\n",
                  s.legacyCompatPlacements)
        var dry = s; dry.dryRun = true
        var out: [String] = []
        try await SetupFlow(dry).uninstall(onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would remove the Valve files Gluon placed") })
        XCTAssertTrue(placed.isRegularFile)
        out = []
        try await SetupFlow(s).uninstall(onLine: { out.append($0) })
        XCTAssertFalse(placed.entryExists)
        XCTAssertTrue(foreign.isRegularFile)
        XCTAssertTrue(edited.isRegularFile, "a file whose content changed is not Gluon's to delete")
        XCTAssertTrue(out.contains("   Removed \(placed.path)"))
        XCTAssertTrue(out.contains { $0.hasPrefix("   Left \(edited.path)") })
        XCTAssertFalse(s.legacyCompatPlacements.entryExists)
    }

    func testUninstallFlowRestoresEverything() async throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        let plist = e.app.appendingPathComponent("Contents/Info.plist")
        let original = try Data(contentsOf: plist)
        try await SetupFlow(s).install(skipGptk: true, setDefault: true)
        try await SetupFlow(s).uninstall()
        XCTAssertEqual(try Data(contentsOf: plist), original)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertFalse(s.link("gluon_proton").entryExists)
        XCTAssertFalse(try String(contentsOf: cfg).contains("gluon_proton"))
    }

    func testUninstallDryRunTouchesNothing() async throws {
        let (_, base) = try makeEnv()
        try await SetupFlow(base).install(skipGptk: true)
        var s = base; s.dryRun = true
        var out: [String] = []
        try await SetupFlow(s).uninstall(onLine: { out.append($0) })
        XCTAssertTrue(s.enablerDestination.isRegularFile)
        XCTAssertTrue(s.link("gluon_proton").isSymlink)
        XCTAssertTrue(out.contains { $0.contains("[dry-run] would restore") })
    }

    // MARK: GPTK
    func testGptkImportFromFolder() async throws {
        let home = tmp(), rt = tmp(), src = tmp()
        try write("lib", src.appendingPathComponent("Eval/redist/lib/external/D3DMetal.framework/x"))
        var imp = GptkImporter(runtime: rt, paths: Paths(home: home))
        imp.verifyAppleSigned = { _ in true }
        XCTAssertEqual(imp.destination(env: [:]), rt.appendingPathComponent("lib/gptk"))
        var out: [String] = []
        try await imp.importToolkit(from: src, onLine: { out.append($0) })
        XCTAssertTrue(rt.appendingPathComponent("lib/gptk/external/D3DMetal.framework/x").isRegularFile)
        XCTAssertTrue(out.last!.contains("GLUON_D3D11"))
    }

    func testGptkImportRefusesCodeNotSignedByApple() async throws {
        let home = tmp(), rt = tmp(), src = tmp()
        try write("lib", src.appendingPathComponent("redist/lib/external/D3DMetal.framework/x"))
        try write("evil", src.appendingPathComponent("redist/lib/external/libd3dshared.dylib"))
        var imp = GptkImporter(runtime: rt, paths: Paths(home: home))
        imp.verifyAppleSigned = { $0.lastPathComponent != "libd3dshared.dylib" }
        do { try await imp.importToolkit(from: src); XCTFail() } catch { XCTAssertEqual(error as? GptkError, .notSignedByApple("libd3dshared.dylib")) }
        XCTAssertFalse(rt.appendingPathComponent("lib/gptk").entryExists)
        XCTAssertEqual(GptkImporter.nativeCode(in: src).map(\.lastPathComponent), ["D3DMetal.framework", "libd3dshared.dylib"])
        // The real codesign check rejects an unsigned look-alike.
        let signed = await GptkImporter(runtime: rt).verifyAppleSigned(src.appendingPathComponent("redist/lib/external/libd3dshared.dylib"))
        XCTAssertFalse(signed)
    }

    func testGptkDestinationAndErrors() async throws {
        let home = tmp(), rt = tmp()
        try write("", rt.appendingPathComponent("share/gluon/staged"))
        let imp = GptkImporter(runtime: rt, paths: Paths(home: home))
        XCTAssertEqual(imp.destination(env: [:]), home.appendingPathComponent("Library/Application Support/gluon/gptk"))
        XCTAssertEqual(imp.destination(env: ["GLUON_GPTK_DIR": "/x/y"]).path, "/x/y")
        let empty = tmp()
        do { try await imp.importToolkit(from: empty); XCTFail() } catch { XCTAssertEqual(error as? GptkError, .noRuntimeFolder) }
        do { try await imp.importDMG(empty.appendingPathComponent("a.zip")); XCTFail() } catch { XCTAssertEqual(error as? GptkError, .notDiskImage) }
        do { try await imp.importToolkit(from: empty.appendingPathComponent("nope")); XCTFail() } catch { if case GptkError.notFound = error {} else { XCTFail() } }
    }

    // MARK: CLI
    func testCLIRuntimeResolutionAndFlags() async throws {
        let (e, s) = try makeEnv()
        let root = tmp()
        XCTAssertEqual(SetupCLI(env: ["GLUON_ROOT": root.path]).defaultRuntime(), root.appendingPathComponent("dist/gluon"))
        XCTAssertEqual(SetupCLI(env: ["GLUON_ROOT": root.path, "GLUON_RUNTIME": "/r"]).defaultRuntime().path, "/r")
        try write("", root.appendingPathComponent("bin/wine"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("bin/wine").path)
        XCTAssertEqual(SetupCLI(env: ["GLUON_ROOT": root.path, "GLUON_RUNTIME": "/r"]).defaultRuntime(), root)
        var out: [String] = [], err: [String] = []
        let cli = SetupCLI(env: ["GLUON_ROOT": root.path], paths: e.paths, steamApp: e.app.path, out: { out.append($0) }, err: { err.append($0) })
        let code = await cli.run(["install-steam", "--runtime", e.runtime.path, "--dry-run", "--skip-gptk", "--set-default"])
        XCTAssertEqual(code, 0)
        XCTAssertTrue(out.contains { $0.contains("[dry-run]") })
        XCTAssertFalse(s.toolsDir.entryExists)
        let bad = await cli.run(["install-steam", "--bogus"]); XCTAssertEqual(bad, 2)
        let missing = await cli.run(["install-steam", "--runtime", "/nonexistent"]); XCTAssertEqual(missing, 1)
        let unknown = await cli.run(["nope"]); XCTAssertEqual(unknown, 2)
    }

    func testCLIFetchLegacyCompatDryRunNeedsNoNetwork() async throws {
        let (e, _) = try makeEnv()
        var out: [String] = [], err: [String] = []
        let cli = SetupCLI(env: ["GLUON_ROOT": tmp().path], paths: e.paths, steamApp: e.app.path,
                           out: { out.append($0) }, err: { err.append($0) })
        let code = await cli.run(["fetch-legacycompat", "--dry-run"])
        XCTAssertEqual(code, 0)
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would download Valve's compatibility files") })
        XCTAssertFalse(e.paths.legacyCompatDir.entryExists)
        let bad = await cli.run(["fetch-legacycompat", "--bogus"])
        XCTAssertEqual(bad, 2)
        XCTAssertTrue(err.last?.contains("fetch-legacycompat") ?? false)
    }

    func testCopyAnchorsReplacesStaleAndKeepsUserFiles() throws {
        let (e, s) = try makeEnv()
        let firstShipped = e.runtime.appendingPathComponent("share/gluon/anchors/1700000000.json")
        let keptShipped = e.runtime.appendingPathComponent("share/gluon/anchors/1794536281.json")
        try write("{\"schema_version\":1,\"steam_build\":\"1700000000\"}", firstShipped)
        try write("{\"schema_version\":1,\"steam_build\":\"1794536281\"}", keptShipped)
        try s.copyAnchors()

        // User-added anchor for a newer build and user-modified file must be preserved;
        // only unmodified Gluon-managed stale anchors are removed on next sync.
        let userAnchor = s.anchorsDestination.appendingPathComponent("1800000000.json")
        let modifiedManaged = s.anchorsDestination.appendingPathComponent("1700000001.json")
        try write("{\"user\":true}", userAnchor)
        try write("{\"modified\":true}", modifiedManaged)
        try fm.removeItem(at: firstShipped)

        try s.copyAnchors()
        XCTAssertTrue(s.anchorsDestination.appendingPathComponent("1794536281.json").isRegularFile)
        XCTAssertFalse(s.anchorsDestination.appendingPathComponent("1700000000.json").entryExists)
        XCTAssertTrue(userAnchor.isRegularFile)
        XCTAssertTrue(modifiedManaged.isRegularFile)
    }

}
