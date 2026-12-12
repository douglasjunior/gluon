import XCTest
@testable import GluonKit

final class LowerDirectXTests: XCTestCase {
    var tmp = ""
    var support = ""
    override func setUp() {
        tmp = makeTemp()
        support = FileSystem.join(tmp, "support")
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func quietOps(dryRun: Bool = false) -> Ops { Ops(dryRun: dryRun, stderr: { _ in }) }

    private func context(_ extra: [String: String] = [:]) -> Context {
        makeContext(tmp, ["SteamAppId": "7670", "GLUON_APP_SUPPORT": support].merging(extra) { a, _ in a })
    }

    /// A game executable whose bytes name the given DLLs.
    private func makeExe(_ dlls: [String], mtime: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> String {
        let path = FileSystem.join(tmp, "game", "Game.exe")
        write(path, "MZ\0PE\0\0" + dlls.map { $0 + ".dll\0" }.joined(), mtime: mtime)
        return path
    }

    private func saved() -> GameState { GameState.load(appSupport: support, appId: "7670") }

    // MARK: prepare

    func testPrepareRecordsTheGenerationsTheExeNames() {
        let exe = makeExe(["d3d9", "d3d10"])
        let state = LowerDirectX.prepare(ctx: context(), env: context().env, args: [exe], ops: quietOps())
        XCTAssertEqual(state?.directX, [.d3d9, .d3d10])
        XCTAssertEqual(saved(), state)
        XCTAssertEqual(saved().exe, FileSystem.absolutePath(exe))
        XCTAssertFalse(saved().useLowerDirectX)
    }

    func testPrepareKeepsTheUsersChoiceAndRescansOnlyWhenTheExeChanged() {
        let exe = makeExe(["d3d9", "d3d10"])
        let c = context()
        _ = LowerDirectX.prepare(ctx: c, env: c.env, args: [exe], ops: quietOps())
        var chosen = saved()
        chosen.useLowerDirectX = true
        try? chosen.save(appSupport: support, appId: "7670", ops: quietOps())

        // Same path and mtime: not scanned again, even though the bytes differ.
        write(exe, "MZ d3d11.dll", mtime: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(LowerDirectX.prepare(ctx: c, env: c.env, args: [exe], ops: quietOps())?.directX, [.d3d9, .d3d10])

        // A new mtime scans again and keeps the choice.
        write(exe, "MZ d3d9.dll d3d11.dll", mtime: Date(timeIntervalSince1970: 1_700_000_100))
        let rescanned = LowerDirectX.prepare(ctx: c, env: c.env, args: [exe], ops: quietOps())
        XCTAssertEqual(rescanned?.directX, [.d3d9, .d3d11])
        XCTAssertEqual(rescanned?.useLowerDirectX, true)
        XCTAssertEqual(saved(), rescanned)
    }

    func testPrepareDoesNothingWithoutAGameToDescribe() {
        let exe = makeExe(["d3d9", "d3d10"])
        let c = context()
        XCTAssertNil(LowerDirectX.prepare(ctx: c, env: c.env, args: [], ops: quietOps()))
        let missing = FileSystem.join(tmp, "nope.exe")
        XCTAssertNil(LowerDirectX.prepare(ctx: c, env: c.env, args: [missing], ops: quietOps()))
        let noApp = makeContext(tmp, ["GLUON_APP_SUPPORT": support])
        XCTAssertNil(LowerDirectX.prepare(ctx: noApp, env: noApp.env, args: [exe], ops: quietOps()))
        let noQuirks = context(["GLUON_NO_QUIRKS": "1"])
        XCTAssertNil(LowerDirectX.prepare(ctx: noQuirks, env: noQuirks.env, args: [exe], ops: quietOps()))
        XCTAssertFalse(FileSystem.exists(support))
    }

    func testDryRunPrepareWritesNothing() {
        let exe = makeExe(["d3d9", "d3d10"])
        let c = context()
        let ops = quietOps(dryRun: true)
        XCTAssertEqual(LowerDirectX.prepare(ctx: c, env: c.env, args: [exe], ops: ops)?.directX, [.d3d9, .d3d10])
        XCTAssertFalse(FileSystem.exists(support))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("write ") && $0.hasSuffix("games/7670.json") })
    }

    // MARK: override composition

    private func overrides(hiding version: DirectXVersion?, _ extra: [String: String] = [:]) -> String {
        let c = context(extra)
        let env = EnvBuilder.build(ctx: c, env: c.env, args: [], hiding: version, ops: quietOps()).env
        return env["WINEDLLOVERRIDES"] ?? ""
    }

    func testNothingIsHiddenByDefault() {
        let value = overrides(hiding: nil)
        XCTAssertFalse(value.contains("d3d10core=d"))
        XCTAssertFalse(value.contains("d3d11=d"))
    }

    func testEachGenerationHidesItsOwnDlls() {
        XCTAssertEqual(LowerDirectX.hidingOverride(.d3d10), "d3d10,d3d10_1,d3d10core=d")
        XCTAssertEqual(LowerDirectX.hidingOverride(.d3d11), "d3d11=d")
        XCTAssertEqual(LowerDirectX.hidingOverride(.d3d9), "d3d9=d")
    }

    func testHidingReplacesTheBackendEntriesOfThatGenerationOnly() {
        // DXMT routes d3d10core and d3d11 as builtin: hiding Direct3D 10 replaces the first and keeps the second.
        let entries = overrides(hiding: .d3d10).split(separator: ";").map(String.init)
        XCTAssertFalse(entries.contains("d3d10core=b"))
        XCTAssertEqual(entries.filter { $0.contains("d3d10core") }, ["d3d10,d3d10_1,d3d10core=d"])
        XCTAssertTrue(entries.contains("d3d11=b"))
        XCTAssertTrue(entries.contains("d3d9=b"))
    }

    func testHidingDirect3D11KeepsDirect3D10() {
        let entries = overrides(hiding: .d3d11).split(separator: ";").map(String.init)
        XCTAssertFalse(entries.contains("d3d11=b"))
        XCTAssertTrue(entries.contains("d3d11=d"))
        XCTAssertTrue(entries.contains("d3d10core=b"))
    }

    func testAnExportedWineDllOverridesStaysLastAndWins() {
        let value = overrides(hiding: .d3d10, ["WINEDLLOVERRIDES": "d3d10=b"])
        XCTAssertTrue(value.hasSuffix(";d3d10=b"))
        XCTAssertTrue(value.contains("d3d10,d3d10_1,d3d10core=d"))
    }

    func testTheChoiceIsLoggedWithAGluonLine() {
        var lines: [String] = []
        let c = context()
        let ops = Ops(dryRun: true, stderr: { lines.append($0) })
        _ = EnvBuilder.build(ctx: c, env: c.env, args: [], hiding: .d3d10, ops: ops)
        XCTAssertEqual(lines, ["gluon: lower DirectX chosen for this game, hiding Direct3D 10 "
                               + "(d3d10, d3d10_1, d3d10core)\n"])
    }
}
