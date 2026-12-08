import CryptoKit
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
    final class Box { var signed: [String] = []; var running = false; var opened: [(String, [String: String])] = [] }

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
        return (Env(home: home, runtime: rt, app: app, paths: paths, signed: box), s)
    }

    func config(_ paths: Paths, _ body: String) throws -> URL {
        let cfg = paths.steamSupport.appendingPathComponent("config/config.vdf")
        try write("\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n\(body)\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n", cfg)
        return cfg
    }
    let legacyEntry = "\t\t\t\t\t\"42\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"gluon\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"250\"\n\t\t\t\t\t}\n"

    // MARK: steps
    func testRegisterToolReplacesLinkAndDropsLegacy() throws {
        let (e, s) = try makeEnv()
        let dir = s.toolsDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("gluon").path, withDestinationPath: "/old")
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("gluon_proton").path, withDestinationPath: "/stale")
        XCTAssertTrue(try s.registerTool())
        XCTAssertEqual(dir.appendingPathComponent("gluon_proton").symlinkDestination, e.runtime.path)
        XCTAssertFalse(dir.appendingPathComponent("gluon").entryExists)
        XCTAssertFalse(try s.registerTool())   // idempotent
        XCTAssertTrue(SteamLibrary(steamSupport: e.paths.steamSupport).toolLinked())
    }

    func testRegisterWine11AndRemoveLinks() throws {
        let (_, base) = try makeEnv()
        var s = base
        let w11 = tmp(); s.wine11Runtime = w11
        try fm.createDirectory(at: s.toolsDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: s.link("gluon-wine11").path, withDestinationPath: "/old")
        XCTAssertTrue(try s.registerWine11Tool())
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

    func testCleanupLegacySignaturesRemovesOnlyExactMatches() throws {
        let (e, s) = try makeEnv()
        let exactData = Data("legacy-exact".utf8)
        let exactHash = SHA256.hash(data: exactData).map { String(format: "%02x", $0) }.joined()
        let exactFile = s.legacySignaturesDir.appendingPathComponent("1790904859.json")
        let modifiedFile = s.legacySignaturesDir.appendingPathComponent("1789086785.json")
        let unrelatedFile = s.legacySignaturesDir.appendingPathComponent("user-custom.json")
        try fm.createDirectory(at: s.legacySignaturesDir, withIntermediateDirectories: true)
        try exactData.write(to: exactFile)
        try Data("modified-by-user".utf8).write(to: modifiedFile)
        try Data("keep-me".utf8).write(to: unrelatedFile)

        s.cleanupLegacySignatures(expectedHashes: ["1790904859.json": exactHash, "1789086785.json": "deadbeef"])
        XCTAssertFalse(exactFile.entryExists)
        XCTAssertTrue(modifiedFile.entryExists)
        XCTAssertTrue(unrelatedFile.entryExists)

        // Even when all matched files are removed, directories are left untouched.
        try fm.removeItem(at: modifiedFile)
        try fm.removeItem(at: unrelatedFile)
        try exactData.write(to: exactFile)
        s.cleanupLegacySignatures(expectedHashes: ["1790904859.json": exactHash])
        XCTAssertFalse(exactFile.entryExists)
        XCTAssertTrue(e.paths.home.appendingPathComponent("Library/Application Support/notproton").entryExists)
    }

    func testUninstallWithoutBackupClearsInjectedVariable() async throws {
        let (_, s) = try makeEnv()
        try await s.installEnabler()
        try fm.removeItem(at: s.plistBackup)
        try await s.uninstallEnabler()
        let d = try PropertyListSerialization.propertyList(from: Data(contentsOf: s.plist), options: [], format: nil) as! [String: Any]
        XCTAssertNil((d["LSEnvironment"] as? [String: Any])?["DYLD_INSERT_LIBRARIES"])
    }

    func testMappingMigratesBacksUpAndSetsDefault() throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, legacyEntry)
        guard case .changed(let backup, let changes) = try s.applyMapping(setDefault: true) else { return XCTFail() }
        XCTAssertNotNil(backup)
        XCTAssertTrue(changes.contains { $0.contains("gluon -> gluon_proton") })
        let text = try String(contentsOf: cfg)
        XCTAssertTrue(text.contains("\"name\"\t\t\"gluon_proton\""))
        XCTAssertTrue(text.contains("\"0\""))
        XCTAssertEqual(try s.applyMapping(setDefault: true), .unchanged)
        XCTAssertEqual(SteamLibrary(steamSupport: e.paths.steamSupport).games().isEmpty, true)  // no manifests
    }

    func testMappingSkippedWhileSteamRunningOrWithoutConfig() throws {
        let (e, s) = try makeEnv()
        XCTAssertEqual(try s.applyMapping(setDefault: true), .skippedNoConfig)
        let cfg = try config(e.paths, legacyEntry)
        let before = try String(contentsOf: cfg)
        e.signed.running = true
        XCTAssertEqual(try s.applyMapping(setDefault: true), .skippedSteamRunning)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testClearMappingBlanksGluonTools() throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, legacyEntry.replacingOccurrences(of: "\"gluon\"", with: "\"gluon_proton\""))
        _ = try s.clearMapping()
        XCTAssertFalse(try String(contentsOf: cfg).contains("gluon_proton"))
    }

    func testSetGlobalDefaultOnThenOffKeepsPerGameChoices() throws {
        let (e, s) = try makeEnv()
        let own = legacyEntry.replacingOccurrences(of: "\"gluon\"", with: "\"gluon_proton\"")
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
        let cfg = try config(e.paths, other + legacyEntry)
        let before = try String(contentsOf: cfg)
        XCTAssertEqual(try s.setGlobalDefault(false), .unchanged)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testSetGlobalDefaultSkippedWhileSteamRunningOrWithoutConfig() throws {
        let (e, s) = try makeEnv()
        XCTAssertEqual(try s.setGlobalDefault(false), .skippedNoConfig)
        let cfg = try config(e.paths, legacyEntry)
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
        _ = try config(e.paths, legacyEntry)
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
        let cfg = try config(e.paths, legacyEntry)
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
        let cfg = try config(e.paths, legacyEntry)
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

    func testLaunchCompatWithoutDefaultOnlyMigratesAndSkipsWhenRunning() async throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, legacyEntry)
        _ = await s.launchCompat(setDefault: false)
        let text = try String(contentsOf: cfg)
        XCTAssertFalse(text.contains("\"0\""))
        XCTAssertTrue(text.contains("gluon_proton"))
        let cfg2 = try config(e.paths, legacyEntry); e.signed.running = true
        let r = await s.launchCompat(setDefault: true)
        XCTAssertEqual(r.mapping, .skippedSteamRunning)
        XCTAssertTrue(r.launched)
        XCTAssertTrue(try String(contentsOf: cfg2).contains("\"name\"\t\t\"gluon\""))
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
        _ = try config(e.paths, legacyEntry)
        var steps: [InstallStep] = [], out: [String] = []
        try await SetupFlow(s).install(skipGptk: true, setDefault: true, onStep: { steps.append($0) }, onLine: { out.append($0) })
        XCTAssertEqual(steps, [.register, .enabler, .setDefault])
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
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would edit \(s.configFile.path)") })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertFalse(s.plistBackup.entryExists)
        XCTAssertTrue(e.signed.signed.isEmpty)
    }

    func testInstallFlowDeclinedAndSteamRunning() async throws {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, legacyEntry)
        var out: [String] = []
        try await SetupFlow(s, autoYes: false, confirm: { _ in false }).install(skipGptk: true, setDefault: true, onLine: { out.append($0) })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertTrue(out.contains { $0.hasPrefix("==>    Skipped: change \(s.steamApp)") })
        e.signed.running = true
        out = []
        try await SetupFlow(s).install(skipGptk: true, setDefault: true, onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.contains("Steam is running; quit it") })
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

    func testUninstallFlowRestoresEverything() async throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, legacyEntry)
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
    func testGptkImportFromFolderMovesWinesD3D12() async throws {
        let home = tmp(), rt = tmp(), src = tmp()
        try write("lib", src.appendingPathComponent("Eval/redist/lib/external/D3DMetal.framework/x"))
        try write("dll", rt.appendingPathComponent("lib/wine/x86_64-windows/d3d12.dll"))
        var imp = GptkImporter(runtime: rt, paths: Paths(home: home))
        imp.verifyAppleSigned = { _ in true }
        XCTAssertEqual(imp.destination(env: [:]), rt.appendingPathComponent("lib/gptk"))
        var out: [String] = []
        try await imp.importToolkit(from: src, onLine: { out.append($0) })
        XCTAssertTrue(rt.appendingPathComponent("lib/gptk/external/D3DMetal.framework/x").isRegularFile)
        XCTAssertTrue(rt.appendingPathComponent("lib/wined3d/x86_64-windows/d3d12.dll").isRegularFile)
        XCTAssertFalse(rt.appendingPathComponent("lib/wine/x86_64-windows/d3d12.dll").entryExists)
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

    func testCopyAnchorsReplacesStaleAndLeavesNotProtonDirs() throws {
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

        let legacyFile = s.legacySignaturesDir.appendingPathComponent("1788400362.json")
        try write("match-me", legacyFile)
        let customHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        let untouched = s.legacySignaturesDir.appendingPathComponent("user-file.json")
        try write("keep", untouched)

        try s.copyAnchors()
        XCTAssertTrue(s.anchorsDestination.appendingPathComponent("1794536281.json").isRegularFile)
        XCTAssertFalse(s.anchorsDestination.appendingPathComponent("1700000000.json").entryExists)
        XCTAssertTrue(userAnchor.isRegularFile)
        XCTAssertTrue(modifiedManaged.isRegularFile)
        XCTAssertTrue(s.legacySignaturesDir.isExistingDirectory)
        XCTAssertTrue(untouched.isRegularFile)

        // Removing matched legacy file still leaves the directory intact.
        try write("", legacyFile)
        s.cleanupLegacySignatures(expectedHashes: ["1788400362.json": customHash])
        XCTAssertFalse(legacyFile.entryExists)
        XCTAssertTrue(s.legacySignaturesDir.isExistingDirectory)
    }

    func testCleanupLegacySignaturesMatchesRealHashAndPreservesMismatch() throws {
        let (_, s) = try makeEnv()
        let sample = Data("gluon-legacy-sample".utf8)
        let realHash = AnchorSync.sha256Hex(sample)
        let matching = s.legacySignaturesDir.appendingPathComponent("1789086785.json")
        let modified = s.legacySignaturesDir.appendingPathComponent("1790904859.json")
        try fm.createDirectory(at: s.legacySignaturesDir, withIntermediateDirectories: true)
        try sample.write(to: matching)
        try Data("different-content".utf8).write(to: modified)

        s.cleanupLegacySignatures(expectedHashes: [
            "1789086785.json": realHash,
            "1790904859.json": realHash,
        ])
        XCTAssertFalse(matching.entryExists)
        XCTAssertTrue(modified.isRegularFile)
    }
}
