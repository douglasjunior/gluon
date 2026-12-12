import XCTest
@testable import GluonKit

final class D3D12RoutingTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testShouldDetectOnlyWhenNothingElseDecidedTheBackend() {
        XCTAssertTrue(D3D12Routing.shouldDetect(env: [:], programExists: true))
        XCTAssertFalse(D3D12Routing.shouldDetect(env: [:], programExists: false))
        XCTAssertFalse(D3D12Routing.shouldDetect(env: ["GLUON_D3D11": "dxmt"], programExists: true))
        XCTAssertFalse(D3D12Routing.shouldDetect(env: ["GLUON_NO_QUIRKS": "1"], programExists: true))
        XCTAssertTrue(D3D12Routing.shouldDetect(env: ["GLUON_D3D11": ""], programExists: true))
    }

    private func d3d12Game() -> String {
        let exe = FileSystem.join(tmp, "steam/steamapps/common/G/g.exe")
        write(exe); write(FileSystem.join(tmp, "steam/steamapps/common/G/Engine/d3d12core.dll"))
        return exe
    }

    func testARoutedGameGetsD3DMetalAndTheNoticeAndReportsWhy() {
        let exe = d3d12Game()
        let c = makeContext(tmp, ["SteamAppId": "7"])
        var msgs: [String] = []
        var env = c.env
        let outcome = D3D12Routing.apply(ctx: c, env: &env, program: exe, ops: Ops(dryRun: true, stderr: { msgs.append($0) }))
        XCTAssertEqual(outcome, .routed(reason: "Engine/d3d12core.dll"))
        XCTAssertEqual(env["GLUON_D3D11"], "d3dmetal")
        XCTAssertEqual(msgs, ["gluon: D3D12 title detected (Engine/d3d12core.dll), using D3DMetal dxgi\n"])
    }

    func testAnExportedBackendOrTheSwitchOrAMissingProgramRoutesNothing() {
        let exe = d3d12Game()
        let c = makeContext(tmp, ["SteamAppId": "7"])
        let ops = Ops(dryRun: true, stderr: { _ in })
        var exported = c.env.merging(["GLUON_D3D11": "dxmt"]) { a, _ in a }
        XCTAssertEqual(D3D12Routing.apply(ctx: c, env: &exported, program: exe, ops: ops), .notRouted)
        XCTAssertEqual(exported["GLUON_D3D11"], "dxmt")
        var off = c.env.merging(["GLUON_NO_QUIRKS": "1"]) { a, _ in a }
        XCTAssertEqual(D3D12Routing.apply(ctx: c, env: &off, program: exe, ops: ops), .notRouted)
        XCTAssertNil(off["GLUON_D3D11"])
        var env = c.env
        XCTAssertEqual(D3D12Routing.apply(ctx: c, env: &env, program: FileSystem.join(tmp, "none.exe"), ops: ops), .notRouted)
        XCTAssertEqual(D3D12Routing.apply(ctx: c, env: &env, program: nil, ops: ops), .notRouted)
        XCTAssertNil(env["GLUON_D3D11"])
    }

    func testAGameThatLooksLikeD3D11IsNotRouted() {
        let exe = FileSystem.join(tmp, "steam/steamapps/common/H/h.exe")
        write(exe)
        let c = makeContext(tmp, ["SteamAppId": "8"])
        var env = c.env
        XCTAssertEqual(D3D12Routing.apply(ctx: c, env: &env, program: exe, ops: Ops(dryRun: true, stderr: { _ in })), .notRouted)
    }

    func testATableDefaultIsNotOverriddenByDetection() {
        let exe = d3d12Game()
        let c = makeContext(tmp, ["SteamAppId": "7"])
        var env = c.env.merging(["GLUON_D3D11": "d3dmetal"]) { a, _ in a }
        XCTAssertEqual(D3D12Routing.apply(ctx: c, env: &env, program: exe, ops: Ops(dryRun: true, stderr: { _ in })), .notRouted)
    }
}
