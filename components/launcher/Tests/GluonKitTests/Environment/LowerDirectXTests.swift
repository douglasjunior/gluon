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

    private func quietOps() -> Ops { testOps(dryRun: true, stderr: { _ in }) }

    private func context(_ extra: [String: String] = [:]) -> Context {
        makeContext(tmp, ["SteamAppId": "7670", "GLUON_APP_SUPPORT": support].merging(extra) { a, _ in a })
    }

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
        let ops = testOps(dryRun: true, stderr: { lines.append($0) })
        _ = EnvBuilder.build(ctx: c, env: c.env, args: [], hiding: .d3d10, ops: ops)
        XCTAssertEqual(lines, ["gluon: lower DirectX chosen for this game, hiding Direct3D 10 "
                               + "(d3d10, d3d10_1, d3d10core)\n"])
    }
}
