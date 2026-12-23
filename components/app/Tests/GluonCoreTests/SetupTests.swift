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

    struct Env { var home: URL; var tool: URL; var app: URL; var paths: Paths; var signed: Box }
    final class Box {
        var signed: [String] = []
        var running = false
        var opened: [(String, [String: String])] = []
        var legacyCompatFetches = 0
        var legacyCompatFailure: Error?
    }

    /// Fake tool (gluon, enabler, anchors), an installed `cx` runtime and a fake Steam.app (Info.plist).
    func makeEnv() throws -> (Env, SteamSetup) {
        let home = tmp(), tool = tmp(), app = tmp().appendingPathComponent("Steam.app")
        try write("#!/bin/sh\n", tool.appendingPathComponent("gluon"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.appendingPathComponent("gluon").path)
        try write("enabler", tool.appendingPathComponent("lib/libgluon_enabler.dylib"))
        try write("{}", tool.appendingPathComponent("share/gluon/anchors/a.json"))
        try write("x", tool.appendingPathComponent("share/gluon/anchors/ignored.txt"))
        let plist = ["CFBundleName": "Steam"] as NSDictionary
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        plist.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        let paths = Paths(home: home)
        try write("cx\n", paths.runtimeDir(.cx).appendingPathComponent("share/gluon/variant"))
        var s = SteamSetup(toolSource: tool, paths: paths, steamApp: app.path)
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
        return (Env(home: home, tool: tool, app: app, paths: paths, signed: box), s)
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
        XCTAssertEqual(dir.appendingPathComponent("gluon_proton").symlinkDestination, e.paths.toolDir.path)
        try s.registerTool()   // idempotent
        XCTAssertEqual(dir.appendingPathComponent("gluon_proton").symlinkDestination, e.paths.toolDir.path)
        XCTAssertTrue(SteamLibrary(steamSupport: e.paths.steamSupport).toolLinked())
        try s.removeToolLink()
        XCTAssertFalse(s.toolLink.entryExists)
    }

    func testInstallToolCopiesTheSourceAndReplacesTheOldTool() throws {
        let (e, s) = try makeEnv()
        try s.installTool()
        XCTAssertTrue(e.paths.toolDir.appendingPathComponent("gluon").isRegularFile)
        XCTAssertFalse(e.paths.toolDir.isSymlink, "the tool is a copy: Gluon.app can move or go away")
        try write("stale", e.paths.toolDir.appendingPathComponent("from-an-older-gluon"))
        try write("enabler v2", e.tool.appendingPathComponent("lib/libgluon_enabler.dylib"))
        try s.installTool()
        XCTAssertFalse(e.paths.toolDir.appendingPathComponent("from-an-older-gluon").entryExists)
        XCTAssertEqual(try String(contentsOf: s.enablerSource), "enabler v2")
        let staged = try fm.contentsOfDirectory(atPath: e.paths.appSupport.path).filter { $0.hasPrefix(".tool-") }
        XCTAssertEqual(staged, [])
        // Installing the installed tool over itself changes nothing.
        var same = s; same.toolSource = e.paths.toolDir
        try same.installTool()
        XCTAssertTrue(e.paths.toolDir.appendingPathComponent("gluon").isRegularFile)
        var broken = s; broken.toolSource = tmp()
        XCTAssertThrowsError(try broken.installTool())
    }

    func testAToolInstallRemovesWorkFoldersAnInterruptedOneLeft() throws {
        let (e, s) = try makeEnv()
        try write("half a copy", e.paths.appSupport.appendingPathComponent(".tool-stale/gluon"))
        try s.installTool()
        XCTAssertEqual(e.paths.toolWorkDirs(), [])
        XCTAssertTrue(e.paths.toolDir.appendingPathComponent("gluon").isRegularFile)
    }

    func testACopyOfGluonWithoutAToolCannotInstallAndSaysWhy() async throws {
        var (_, s) = try makeEnv()
        s.toolSource = nil
        XCTAssertFalse(s.toolSourceIsComplete)
        XCTAssertThrowsError(try s.installTool()) { error in
            XCTAssertEqual("\(error)", "this copy of Gluon holds no tool to install; download Gluon again")
        }
    }

    func testEnablerInstallAndUninstallRoundTrip() async throws {
        let (e, s) = try makeEnv()
        try s.installTool()
        let plist = e.app.appendingPathComponent("Contents/Info.plist")
        let original = try Data(contentsOf: plist)
        try await s.installEnabler()
        XCTAssertEqual(e.signed.signed, [e.app.path])
        XCTAssertEqual(try String(contentsOf: s.enablerDestination), "enabler")
        let d = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), options: [], format: nil) as! [String: Any]
        XCTAssertEqual((d["LSEnvironment"] as! [String: String])["DYLD_INSERT_LIBRARIES"], s.enablerDestination.path)
        XCTAssertEqual(d["CFBundleName"] as? String, "Steam")
        XCTAssertEqual(try Data(contentsOf: s.plistBackup), original)
        XCTAssertTrue(s.anchorsDestination.appendingPathComponent("a.json").isRegularFile)
        XCTAssertFalse(s.anchorsDestination.appendingPathComponent("ignored.txt").entryExists)
        // Installing twice keeps the first backup (the pristine plist).
        try await s.installEnabler()
        XCTAssertEqual(try Data(contentsOf: s.plistBackup), original)
        let changed = try await s.uninstallEnabler()
        XCTAssertTrue(changed)
        XCTAssertEqual(try Data(contentsOf: plist), original)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertFalse(s.plistBackup.entryExists)
        XCTAssertEqual(e.signed.signed.count, 3)
    }

    func testSteamSelfUpdateRefreshesPlistBackup() async throws {
        let (_, s) = try makeEnv()
        try s.installTool()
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

    /// macOS without App Management: files in Steam.app can be deleted but none can be created.
    private func denyNewFiles(in directory: URL) throws {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny add_file", directory.path]
        try chmod.run()
        chmod.waitUntilExit()
        XCTAssertEqual(chmod.terminationStatus, 0)
    }

    func testAnInstallMacOSRefusesLeavesTheInstalledEnablerInSteam() async throws {
        let (_, s) = try makeEnv()
        try s.installTool()
        try await s.installEnabler()
        try write("old enabler", s.enablerDestination)
        let plist = try Data(contentsOf: s.plist)
        try denyNewFiles(in: s.enablerDestination.deletingLastPathComponent())

        do { try await s.installEnabler(); XCTFail("the copy was not refused") } catch {}

        XCTAssertEqual(try? String(contentsOf: s.enablerDestination, encoding: .utf8), "old enabler",
                       "Steam's Info.plist still names it, and Steam does not start without it")
        XCTAssertEqual(try Data(contentsOf: s.plist), plist)
    }

    func testAnUninstallNeverLeavesSteamWithoutItsInfoPlist() async throws {
        let (_, s) = try makeEnv()
        let shipped = try Data(contentsOf: s.plist)
        try s.installTool()
        try await s.installEnabler()
        try denyNewFiles(in: s.plist.deletingLastPathComponent())

        try? await s.uninstallEnabler()

        XCTAssertEqual(try? Data(contentsOf: s.plist), shipped)
    }

    func testUninstallWithoutBackupClearsInjectedVariable() async throws {
        let (_, s) = try makeEnv()
        try s.installTool()
        try await s.installEnabler()
        try fm.removeItem(at: s.plistBackup)
        try await s.uninstallEnabler()
        let d = try PropertyListSerialization.propertyList(from: Data(contentsOf: s.plist), options: [], format: nil) as! [String: Any]
        XCTAssertNil((d["LSEnvironment"] as? [String: Any])?["DYLD_INSERT_LIBRARIES"])
    }

    func testUninstallLeavesASteamAppWithoutGluonUntouched() async throws {
        let (e, s) = try makeEnv()
        try s.installTool()
        let original = try Data(contentsOf: s.plist)
        let changed = try await s.uninstallEnabler()
        XCTAssertFalse(changed)
        XCTAssertEqual(try Data(contentsOf: s.plist), original)
        XCTAssertTrue(e.signed.signed.isEmpty, "a Steam.app without Gluon is never re-signed")
    }

    func testUninstallAfterSteamReplacedItsPlistDropsTheStaleBackupOnly() async throws {
        let (e, s) = try makeEnv()
        try s.installTool()
        try await s.installEnabler()
        // Steam updates itself: its new bundle has a pristine Info.plist and no enabler.
        var root = try PropertyListSerialization.propertyList(from: Data(contentsOf: s.plist), options: [], format: nil) as! [String: Any]
        root.removeValue(forKey: "LSEnvironment"); root["CFBundleVersion"] = "updated"
        let updated = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        try updated.write(to: s.plist)
        try fm.removeItem(at: s.enablerDestination)
        let signedBefore = e.signed.signed.count
        let changed = try await s.uninstallEnabler()
        XCTAssertFalse(changed)
        XCTAssertEqual(try Data(contentsOf: s.plist), updated, "Steam's newer plist is not rolled back")
        XCTAssertFalse(s.plistBackup.entryExists)
        XCTAssertEqual(e.signed.signed.count, signedBefore)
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
        XCTAssertFalse(s.toolLink.entryExists)
        XCTAssertEqual(try String(contentsOf: cfg), before)
    }

    func testLaunchCompatRegistersMapsAndOpens() async throws {
        let (e, s) = try makeEnv()
        let cfg = try config(e.paths, gameEntry)
        let r = await s.launchCompat(setDefault: true)
        XCTAssertTrue(r.launched)
        if case .changed = r.mapping {} else { XCTFail("\(r.mapping)") }
        XCTAssertTrue(try String(contentsOf: cfg).contains("\"0\""))
        XCTAssertEqual(s.toolLink.symlinkDestination, e.paths.toolDir.path)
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
        XCTAssertFalse(e.paths.toolDir.entryExists)
        XCTAssertTrue(r.launched); XCTAssertTrue(e.signed.opened.isEmpty)
        XCTAssertFalse(s.toolLink.entryExists)
        try fm.removeItem(at: e.tool.appendingPathComponent("lib/libgluon_enabler.dylib"))
        s.dryRun = false
        let again = await s.launchCompat(setDefault: true)
        XCTAssertFalse(again.launched)
    }

    // MARK: flows
    func testInstallFlowStepsAndLog() async throws {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, gameEntry)
        var steps: [InstallStep] = [], out: [String] = []
        try await testFlow(s).install(defaultVariant: .cx, skipGptk: true, setDefault: true, onStep: { steps.append($0) }, onLine: { out.append($0) })
        XCTAssertEqual(steps, [.legacyCompat, .register, .enabler, .setDefault])
        XCTAssertEqual(e.signed.legacyCompatFetches, 1)
        XCTAssertTrue(out.contains { $0.hasPrefix("==> Registering Gluon") })
        XCTAssertTrue(s.toolLink.isSymlink)
        XCTAssertTrue(s.enablerDestination.isRegularFile)
        XCTAssertTrue(try String(contentsOf: s.configFile).contains("\"0\""))
        XCTAssertEqual(GluonSettings.load(e.paths).defaultVariant, .cx)
    }

    func testTryOutFlowSavesTheRuntimeChoiceAndOpensSteamWithGluon() async throws {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, gameEntry)
        var steps: [InstallStep] = [], out: [String] = []
        let r = try await testFlow(s).tryOut(defaultVariant: .cx, setDefault: true, onStep: { steps.append($0) },
                                             onLine: { out.append($0) })
        XCTAssertTrue(r.launched)
        XCTAssertEqual(steps, [.legacyCompat, .openSteam])
        XCTAssertEqual(e.signed.legacyCompatFetches, 1, "a try-out gets Valve's files like an install")
        XCTAssertEqual(GluonSettings.load(e.paths).defaultVariant, .cx, "games that choose none use the chosen runtime")
        XCTAssertTrue(try String(contentsOf: s.configFile).contains("\"0\""))
        XCTAssertEqual(e.signed.opened.count, 1)
        XCTAssertTrue(e.signed.signed.isEmpty, "a try-out never re-signs Steam.app")
        XCTAssertTrue(out.contains { $0.hasPrefix("==> Opening Steam with Gluon") })
    }

    func testTryOutFlowNeedsTheRuntimeInstalledFirst() async throws {
        let (e, s) = try makeEnv()
        do {
            _ = try await testFlow(s).tryOut(defaultVariant: .arm64, setDefault: false)
            XCTFail("opened Steam without the arm64 runtime")
        } catch {
            XCTAssertTrue("\(error)".contains("arm64 runtime is not installed"))
        }
        XCTAssertTrue(e.signed.opened.isEmpty)
        XCTAssertNil(GluonSettings.load(e.paths).defaultVariant)
    }

    func testInstallFlowDryRunChangesNothing() async throws {
        let (e, base) = try makeEnv()
        var s = base; s.dryRun = true
        var out: [String] = []
        try await testFlow(s).install(defaultVariant: .arm64, setDefault: true, onLine: { out.append($0) })
        // A dry run walks every step and says what it would do, asking nothing, even before the runtime is there.
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would copy \(e.tool.path)") })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would set defaultVariant to arm64") })
        XCTAssertFalse(e.paths.settingsFile.entryExists)
        XCTAssertFalse(e.paths.toolDir.entryExists)
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would change \(s.steamApp)") })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would download Valve's compatibility files") })
        XCTAssertEqual(e.signed.legacyCompatFetches, 0)
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would edit \(s.configFile.path)") })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertFalse(s.plistBackup.entryExists)
        XCTAssertTrue(e.signed.signed.isEmpty)
    }

    func testInstallChecksTheToolkitWhateverTheDefaultRuntime() async throws {
        // A DirectX 12 game runs on the runtime with D3DMetal whichever is the default, so ARM native checks it too.
        for variant in WineVariant.allCases {
            let (_, base) = try makeEnv()
            var s = base; s.dryRun = true
            var out: [String] = []
            try await testFlow(s).install(defaultVariant: variant, onLine: { out.append($0) })
            XCTAssertTrue(out.contains("[dry-run] would open Apple's Game Porting Toolkit download page"), "\(variant)")
        }
    }

    func testInstallFlowDeclinedAndSteamRunning() async throws {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, gameEntry)
        var out: [String] = []
        try await testFlow(s, autoYes: false, confirm: { _ in false }).install(defaultVariant: .cx, skipGptk: true, setDefault: true, onLine: { out.append($0) })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertTrue(out.contains { $0.hasPrefix("   Skipped: change \(s.steamApp)") })
        e.signed.running = true
        out = []
        try await testFlow(s).install(defaultVariant: .cx, skipGptk: true, setDefault: true, onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.contains("Steam is running; quit it") })
    }

    func testInstallGoesOnWhenValvesFilesCannotBeFetched() async throws {
        let (e, s) = try makeEnv()
        e.signed.legacyCompatFailure = SetupError("could not download steam_client_ubuntu12 from Valve: offline")
        var out: [String] = []
        try await testFlow(s).install(defaultVariant: .cx, skipGptk: true, onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.contains("Could not get them: could not download") })
        XCTAssertTrue(s.toolLink.isSymlink)
        XCTAssertTrue(s.enablerDestination.isRegularFile)
    }

    func testTryOutAfterAnUninstallGetsValvesFilesAgain() async throws {
        let (e, s) = try makeEnv()
        _ = try await testFlow(s).tryOut(defaultVariant: .cx, setDefault: false)
        try await testFlow(s).uninstall()
        _ = try await testFlow(s).tryOut(defaultVariant: .cx, setDefault: false)
        XCTAssertEqual(e.signed.legacyCompatFetches, 2, "the uninstall removed them, so the next try-out fetches again")
    }

    func testTryOutGoesOnWhenValvesFilesCannotBeFetched() async throws {
        let (e, s) = try makeEnv()
        e.signed.legacyCompatFailure = SetupError("could not download steam_client_ubuntu12 from Valve: offline")
        var out: [String] = []
        let r = try await testFlow(s).tryOut(defaultVariant: .cx, setDefault: false, onLine: { out.append($0) })
        XCTAssertTrue(r.launched)
        XCTAssertTrue(out.contains { $0.contains("Could not get them: could not download") })
    }

    func testFetchingValvesFilesAloneReportsItsFailure() async throws {
        let (e, s) = try makeEnv()
        try await testFlow(s).fetchLegacyCompat()
        XCTAssertEqual(e.signed.legacyCompatFetches, 1)
        e.signed.legacyCompatFailure = SetupError("offline")
        do { try await testFlow(s).fetchLegacyCompat(); XCTFail() } catch { XCTAssertEqual("\(error)", "offline") }
    }

    func testInstallNeedsTheToolAndTheDefaultRuntime() async throws {
        let (e, s) = try makeEnv()
        var noTool = s; noTool.toolSource = tmp()
        do { try await testFlow(noTool).install(defaultVariant: .cx, skipGptk: true); XCTFail() } catch {
            XCTAssertTrue("\(error)".contains("no Gluon tool"))
        }
        do { try await testFlow(s).install(defaultVariant: .arm64, skipGptk: true); XCTFail() } catch {
            XCTAssertTrue("\(error)".contains("arm64 runtime is not installed"))
        }
        XCTAssertFalse(s.toolLink.entryExists)
        XCTAssertNil(GluonSettings.load(e.paths).defaultVariant)
    }

    // MARK: runtimes
    private let releaseHash = String(repeating: "c", count: 64)

    private func release() -> RuntimeRelease {
        RuntimeRelease(hash: releaseHash, url: URL(string: "https://example.invalid/gluon-runtime-arm64.tar.xz")!,
                       sha256: Hashing.sha256Hex(Data("archive".utf8)), size: 7)
    }

    /// A flow whose runtime installer downloads "archive" and unpacks an arm64 runtime with `releaseHash`.
    private func flowWithFakeDownloads(_ s: SteamSetup, downloads: Box) -> SetupFlow {
        var flow = testFlow(s)
        flow.runtimes.macOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        let hash = releaseHash
        flow.runtimes.download = { _, file, _ in
            downloads.legacyCompatFetches += 1
            try Data("archive".utf8).write(to: file)
        }
        flow.runtimes.unpack = { _, folder in
            let runtime = folder.appendingPathComponent("runtime/share/gluon")
            try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
            try Data("arm64".utf8).write(to: runtime.appendingPathComponent("variant"))
            try Data(hash.utf8).write(to: runtime.appendingPathComponent("runtime-hash"))
            let bin = folder.appendingPathComponent("runtime/bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try Data("loader".utf8).write(to: bin.appendingPathComponent("wine"))
        }
        return flow
    }

    func testProvideRuntimeDownloadsOnlyWhatIsMissingOrOutdated() async throws {
        let (e, s) = try makeEnv()
        let downloads = Box()
        let flow = flowWithFakeDownloads(s, downloads: downloads)
        var out: [String] = []
        try await flow.provideRuntime(.download(.arm64, release()), onLine: { out.append($0) })
        XCTAssertEqual(downloads.legacyCompatFetches, 1)
        XCTAssertEqual(RuntimeStore(paths: e.paths).installed(.arm64)?.hash, releaseHash)
        try await flow.provideRuntime(.download(.arm64, release()), onLine: { out.append($0) })
        XCTAssertEqual(downloads.legacyCompatFetches, 1, "the same runtime is not downloaded again")
        XCTAssertTrue(out.contains("   It is installed and up to date."))
        try await flow.install(defaultVariant: .arm64, skipGptk: true)
        XCTAssertEqual(GluonSettings.load(e.paths).defaultVariant, .arm64)
    }

    func testAnUnsupportedRuntimeIsNeitherDownloadedNorMadeTheDefault() async throws {
        let (e, s) = try makeEnv()
        let downloads = Box()
        var flow = flowWithFakeDownloads(s, downloads: downloads)
        flow.runtimes.macOS = OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0)
        do {
            try await flow.provideRuntime(.download(.arm64, release()))
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual("\(error)", "the arm64 runtime needs macOS 26 or later, and this Mac has macOS 15.4")
        }
        do {
            try await flow.install(defaultVariant: .arm64, skipGptk: true)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertTrue("\(error)".contains("needs macOS 26"))
        }
        XCTAssertEqual(downloads.legacyCompatFetches, 0)
        XCTAssertNil(GluonSettings.load(e.paths).defaultVariant)
    }

    func testProvideRuntimeDryRunDownloadsNothing() async throws {
        let (e, base) = try makeEnv()
        var s = base; s.dryRun = true
        let downloads = Box()
        var out: [String] = []
        try await flowWithFakeDownloads(s, downloads: downloads)
            .provideRuntime(.download(.arm64, release()), onLine: { out.append($0) })
        XCTAssertEqual(downloads.legacyCompatFetches, 0)
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would download https://example.invalid/") })
        XCTAssertFalse(e.paths.runtimeDir(.arm64).entryExists)
    }

    func testProvideRuntimeLinksDevelopmentRuntimes() async throws {
        let (e, s) = try makeEnv()
        let built = tmp()
        try write("arm64", built.appendingPathComponent("share/gluon/variant"))
        try await testFlow(s).provideRuntime(.link([.arm64: built]))
        XCTAssertEqual(e.paths.runtimeDir(.arm64).symlinkDestination, built.path)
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
        try await testFlow(dry).uninstall(onLine: { out.append($0) })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would remove the Valve files Gluon placed") })
        XCTAssertTrue(placed.isRegularFile)
        out = []
        try await testFlow(s).uninstall(onLine: { out.append($0) })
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
        try await testFlow(s).install(defaultVariant: .cx, skipGptk: true, setDefault: true)
        try await testFlow(s).uninstall()
        XCTAssertEqual(try Data(contentsOf: plist), original)
        XCTAssertFalse(s.enablerDestination.entryExists)
        XCTAssertFalse(s.toolLink.entryExists)
        XCTAssertFalse(try String(contentsOf: cfg).contains("gluon_proton"))
    }

    func testUninstallDryRunTouchesNothing() async throws {
        let (_, base) = try makeEnv()
        try await testFlow(base).install(defaultVariant: .cx, skipGptk: true)
        var s = base; s.dryRun = true
        var out: [String] = []
        try await testFlow(s).uninstall(onLine: { out.append($0) })
        XCTAssertTrue(s.enablerDestination.isRegularFile)
        XCTAssertTrue(s.toolLink.isSymlink)
        XCTAssertTrue(out.contains { $0.contains("[dry-run] would restore") })
    }

    // MARK: GPTK
    func testGptkImportFromFolder() async throws {
        let home = tmp(), src = tmp()
        try write("lib", src.appendingPathComponent("Eval/redist/lib/external/D3DMetal.framework/x"))
        var imp = GptkImporter(paths: Paths(home: home))
        imp.verifyAppleSigned = { _ in true }
        let dest = imp.destination(env: [:])
        XCTAssertEqual(dest, home.appendingPathComponent("Library/Application Support/gluon/gptk"))
        var out: [String] = []
        try await imp.importToolkit(from: src, onLine: { out.append($0) })
        XCTAssertTrue(dest.appendingPathComponent("external/D3DMetal.framework/x").isRegularFile)
        XCTAssertTrue(imp.isImported(env: [:]))
        XCTAssertTrue(out.last!.contains("GLUON_D3D11"))
    }

    func testGptkImportRefusesCodeNotSignedByApple() async throws {
        let home = tmp(), src = tmp()
        try write("lib", src.appendingPathComponent("redist/lib/external/D3DMetal.framework/x"))
        try write("evil", src.appendingPathComponent("redist/lib/external/libd3dshared.dylib"))
        var imp = GptkImporter(paths: Paths(home: home))
        imp.verifyAppleSigned = { $0.lastPathComponent != "libd3dshared.dylib" }
        do { try await imp.importToolkit(from: src); XCTFail() } catch { XCTAssertEqual(error as? GptkError, .notSignedByApple("libd3dshared.dylib")) }
        XCTAssertFalse(imp.destination(env: [:]).entryExists)
        XCTAssertEqual(GptkImporter.nativeCode(in: src).map(\.lastPathComponent), ["D3DMetal.framework", "libd3dshared.dylib"])
        // The real codesign check rejects an unsigned look-alike.
        let signed = await GptkImporter().verifyAppleSigned(src.appendingPathComponent("redist/lib/external/libd3dshared.dylib"))
        XCTAssertFalse(signed)
    }

    func testAnImportedToolkitServesEveryRuntimeAndFollowsTheOverride() throws {
        let home = tmp(), custom = tmp()
        let imp = GptkImporter(paths: Paths(home: home))
        XCTAssertFalse(imp.isImported(env: [:]))
        try write("x", imp.destination(env: [:]).appendingPathComponent("external/D3DMetal.framework/x"))
        XCTAssertTrue(imp.isImported(env: [:]))
        XCTAssertFalse(imp.isImported(env: [EnvKey.gptkDir: custom.path]))
        try write("x", custom.appendingPathComponent("wine/d3d12.dll"))
        XCTAssertTrue(imp.isImported(env: [EnvKey.gptkDir: custom.path]))
    }

    func testGptkDestinationAndErrors() async throws {
        let imp = GptkImporter(paths: Paths(home: tmp()))
        XCTAssertEqual(imp.destination(env: [EnvKey.gptkDir: "/x/y"]).path, "/x/y")
        let empty = tmp()
        do { try await imp.importToolkit(from: empty); XCTFail() } catch { XCTAssertEqual(error as? GptkError, .noRuntimeFolder) }
        do { try await imp.importDMG(empty.appendingPathComponent("a.zip")); XCTFail() } catch { XCTAssertEqual(error as? GptkError, .notDiskImage) }
        do { try await imp.importToolkit(from: empty.appendingPathComponent("nope")); XCTFail() } catch { if case GptkError.notFound = error {} else { XCTFail() } }
    }

    // MARK: CLI
    func testCLIParsesTheDevelopmentInstall() throws {
        let root = tmp(), tool = tmp(), arm = tmp()
        var err: [String] = []
        let cli = testCLI(env: ["GLUON_ROOT": root.path], paths: Paths(home: tmp()), err: { err.append($0) })
        let parsed = try XCTUnwrap(cli.parseInstallOptions(["--tool", tool.path, "--runtime", "arm64=\(arm.path)",
                                                            "--default-variant", "arm64", "--dry-run", "--yes"]).options)
        XCTAssertEqual(parsed.tool, tool)
        XCTAssertEqual(parsed.runtimes, [.arm64: arm])
        XCTAssertEqual(parsed.defaultVariant, .arm64)
        XCTAssertTrue(parsed.dryRun && parsed.assumeYes && !parsed.setDefault && !parsed.skipGptk)
        XCTAssertEqual(cli.parseInstallOptions(["--runtime", "riscv=\(arm.path)"]).exitCode, 2)
        XCTAssertEqual(cli.parseInstallOptions(["--runtime", arm.path]).exitCode, 2)
        XCTAssertEqual(cli.parseInstallOptions(["--runtime", "cx=/nonexistent"]).exitCode, 1)
        XCTAssertEqual(cli.parseInstallOptions(["--default-variant", "x86"]).exitCode, 2)
        XCTAssertEqual(cli.parseInstallOptions(["--tool"]).exitCode, 2)
    }

    func testCLIDefaultsToTheCheckoutsBuildAndPicksTheDefaultVariant() throws {
        let root = tmp()
        let cli = testCLI(env: ["GLUON_ROOT": root.path], paths: Paths(home: tmp()))
        var options = try XCTUnwrap(cli.parseInstallOptions([]).options)
        XCTAssertEqual(options.tool, root.appendingPathComponent("dist/tool"))
        XCTAssertEqual(options.runtimes, [:])
        XCTAssertNil(cli.defaultVariant(for: options))
        try fm.createDirectory(at: root.appendingPathComponent("dist/runtimes/arm64"), withIntermediateDirectories: true)
        options = try XCTUnwrap(cli.parseInstallOptions([]).options)
        XCTAssertEqual(Array(options.runtimes.keys), [.arm64])
        XCTAssertEqual(cli.defaultVariant(for: options), .arm64, "the only runtime built")
        try fm.createDirectory(at: root.appendingPathComponent("dist/runtimes/cx"), withIntermediateDirectories: true)
        options = try XCTUnwrap(cli.parseInstallOptions([]).options)
        XCTAssertEqual(cli.defaultVariant(for: options), .cx)
        options.defaultVariant = .arm64
        XCTAssertEqual(cli.defaultVariant(for: options), .arm64)
    }

    /// The CLI's own SteamSetup signs and edits for real, so only its dry runs are exercised here; the flow tests
    /// cover the effects.
    func testCLIInstallAndUninstallDryRuns() async throws {
        let (e, s) = try makeEnv()
        let built = tmp()
        try write("arm64", built.appendingPathComponent("share/gluon/variant"))
        var out: [String] = [], err: [String] = []
        let cli = testCLI(env: ["GLUON_ROOT": tmp().path], paths: e.paths, steamApp: e.app.path,
                           out: { out.append($0) }, err: { err.append($0) })
        let install = await cli.run(["install", "--tool", e.tool.path, "--runtime", "arm64=\(built.path)",
                                     "--default-variant", "arm64", "--dry-run", "--skip-gptk", "--set-default"])
        XCTAssertEqual(install, 0, err.joined(separator: "\n"))
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would link \(e.paths.runtimeDir(.arm64).path)") })
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would set defaultVariant to arm64") })
        XCTAssertFalse(s.toolsDir.entryExists)
        XCTAssertFalse(e.paths.runtimeDir(.arm64).entryExists)
        out = []
        let uninstall = await cli.run(["uninstall", "--dry-run"])
        XCTAssertEqual(uninstall, 0, err.joined(separator: "\n"))
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would remove \(s.toolLink.path)") })
        let bad = await cli.run(["uninstall", "--bogus"]); XCTAssertEqual(bad, 2)
        let unknown = await cli.run(["install-steam"]); XCTAssertEqual(unknown, 2)
        let gptk = await cli.run(["import-gptk", "--dist", "x", "y"]); XCTAssertEqual(gptk, 2)
        let noRuntime = await testCLI(env: ["GLUON_ROOT": tmp().path], paths: Paths(home: tmp()), err: { err.append($0) })
            .run(["install", "--tool", e.tool.path, "--dry-run"])
        XCTAssertEqual(noRuntime, 1)
        XCTAssertTrue(err.last?.contains("no runtime to install") ?? false)
    }

    func testCLIFetchLegacyCompatDryRunNeedsNoNetwork() async throws {
        let (e, _) = try makeEnv()
        var out: [String] = [], err: [String] = []
        let cli = testCLI(env: ["GLUON_ROOT": tmp().path], paths: e.paths, steamApp: e.app.path,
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
        let firstShipped = e.tool.appendingPathComponent("share/gluon/anchors/1700000000.json")
        let keptShipped = e.tool.appendingPathComponent("share/gluon/anchors/1794536281.json")
        try write("{\"schema_version\":1,\"steam_build\":\"1700000000\"}", firstShipped)
        try write("{\"schema_version\":1,\"steam_build\":\"1794536281\"}", keptShipped)
        try s.installTool()
        try s.copyAnchors()

        // User-added anchor for a newer build and user-modified file must be preserved;
        // only unmodified Gluon-managed stale anchors are removed on next sync.
        let userAnchor = s.anchorsDestination.appendingPathComponent("1800000000.json")
        let modifiedManaged = s.anchorsDestination.appendingPathComponent("1700000001.json")
        try write("{\"user\":true}", userAnchor)
        try write("{\"modified\":true}", modifiedManaged)
        try fm.removeItem(at: firstShipped)

        try s.installTool()
        try s.copyAnchors()
        XCTAssertTrue(s.anchorsDestination.appendingPathComponent("1794536281.json").isRegularFile)
        XCTAssertFalse(s.anchorsDestination.appendingPathComponent("1700000000.json").entryExists)
        XCTAssertTrue(userAnchor.isRegularFile)
        XCTAssertTrue(modifiedManaged.isRegularFile)
    }

}
