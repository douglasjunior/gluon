import XCTest
import GluonKit
@testable import GluonCore

/// An install made by another build of Gluon is told from the installed files, and setting up over it starts Gluon's
/// records over (ADR 0077).
extension SetupTests {
    private func installed() async throws -> (Env, SteamSetup) {
        let (e, s) = try makeEnv()
        _ = try config(e.paths, gameEntry)
        try await testFlow(s).install(defaultVariant: .cx)
        return (e, s)
    }

    /// Settings, a per-game choice and the things a new build's setup must leave alone.
    private func recordChoices(_ e: Env) throws -> (game: URL, kept: [URL]) {
        var settings = GluonSettings.load(e.paths)
        settings.msync = false
        try settings.save(e.paths)
        let game = e.paths.gamesDir.appendingPathComponent("42.json")
        try write("{\"variant\":\"arm64\"}", game)
        let kept = [e.paths.runtimeDir(.cx).appendingPathComponent("share/gluon/variant"),
                    e.paths.appSupport.appendingPathComponent("gptk/marker"),
                    e.paths.steamSupport.appendingPathComponent("steamapps/compatdata/42/pfx/save.dat")]
        for file in kept.dropFirst() { try write("keep", file) }
        return (game, kept)
    }

    private func updateGluon(_ e: Env) throws {
        try write("#!/bin/sh\n# newer\n", e.tool.appendingPathComponent("gluon"))
    }

    func testAFreshInstallNeedsNoSetupAgain() async throws {
        let (_, s) = try makeEnv()
        XCTAssertFalse(s.needsSetupAgain(), "nothing is installed yet")
        let (_, after) = try await installed()
        XCTAssertFalse(after.needsSetupAgain())
    }

    func testEachInstalledPartIsComparedWithTheOneThisGluonCarries() async throws {
        let changes: [(String, (Env, SteamSetup) throws -> Void)] = [
            ("the tool", { e, _ in try self.updateGluon(e) }),
            ("the enabler in Steam.app", { _, s in try self.write("old enabler", s.enablerDestination) }),
            ("the anchors the enabler reads", { _, s in
                try self.write("{ }", s.anchorsDestination.appendingPathComponent("a.json")) }),
            ("an anchor file this Gluon adds", { e, _ in
                try self.write("{}", e.tool.appendingPathComponent("share/gluon/anchors/b.json")) }),
        ]
        for (what, change) in changes {
            let (e, s) = try await installed()
            try change(e, s)
            XCTAssertTrue(s.needsSetupAgain(), what)
        }
    }

    func testACopyWithoutAToolNeverAsksForASetup() async throws {
        var (_, s) = try await installed()
        try write("old enabler", s.enablerDestination)
        s.toolSource = nil
        XCTAssertFalse(s.needsSetupAgain())
    }

    func testATryOutIsComparedByItsToolAndAnchorsAlone() async throws {
        let (e, s) = try makeEnv()
        _ = try await testFlow(s).tryOut(defaultVariant: .cx, setDefault: false)
        XCTAssertFalse(s.needsSetupAgain())
        try updateGluon(e)
        XCTAssertTrue(s.needsSetupAgain())
    }

    func testInstallingOverAnotherBuildResetsGluonsRecordsAndNothingElse() async throws {
        let (e, s) = try await installed()
        let (game, kept) = try recordChoices(e)
        try updateGluon(e)
        var out: [String] = []
        try await testFlow(s).install(defaultVariant: .cx, onLine: { out.append($0) })
        XCTAssertFalse(game.entryExists)
        XCTAssertTrue(GluonSettings.load(e.paths).msync, "settings are back to their defaults")
        XCTAssertEqual(GluonSettings.load(e.paths).defaultVariant, .cx, "setup writes its own choice again")
        XCTAssertEqual(kept.filter { !$0.isRegularFile }, [])
        XCTAssertTrue(try String(contentsOf: s.configFile).contains("\"42\""), "Steam's per-game choice stays")
        XCTAssertTrue(out.contains { $0.hasPrefix("==> Resetting") })
        XCTAssertFalse(s.needsSetupAgain())
    }

    func testATryOutOverAnotherBuildResetsTheRecordsToo() async throws {
        let (e, s) = try await installed()
        let (game, _) = try recordChoices(e)
        try updateGluon(e)
        _ = try await testFlow(s).tryOut(defaultVariant: .cx, setDefault: false)
        XCTAssertFalse(game.entryExists)
        XCTAssertTrue(GluonSettings.load(e.paths).msync)
    }

    func testInstallingTheSameBuildAgainKeepsTheRecords() async throws {
        let (e, s) = try await installed()
        let (game, _) = try recordChoices(e)
        try await testFlow(s).install(defaultVariant: .cx)
        XCTAssertTrue(game.isRegularFile)
        XCTAssertFalse(GluonSettings.load(e.paths).msync)
    }

    func testADryRunOverAnotherBuildKeepsTheRecords() async throws {
        let (e, base) = try await installed()
        let (game, _) = try recordChoices(e)
        try updateGluon(e)
        var s = base
        s.dryRun = true
        var out: [String] = []
        try await testFlow(s).install(defaultVariant: .cx, onLine: { out.append($0) })
        XCTAssertTrue(game.isRegularFile)
        XCTAssertTrue(out.contains { $0.hasPrefix("[dry-run] would remove \(e.paths.settingsFile.path)") })
    }

    /// Anchors and enabler are one build's pair: a refused Steam.app change must not leave new anchors to an old
    /// enabler.
    func testARefusedSteamAppChangeLeavesTheAnchorsAsTheyWere() async throws {
        let (e, s) = try await installed()
        try write("{ \"newer\": true }", e.paths.toolDir.appendingPathComponent("share/gluon/anchors/a.json"))
        let folder = s.enablerDestination.deletingLastPathComponent().path
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        do {
            try await s.installEnabler()
            XCTFail("installed into a folder that takes no write")
        } catch {}
        XCTAssertEqual(try String(contentsOf: s.anchorsDestination.appendingPathComponent("a.json")), "{}")
    }
}
