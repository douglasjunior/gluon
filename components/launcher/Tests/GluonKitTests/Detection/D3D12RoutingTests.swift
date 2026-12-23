import XCTest
@testable import GluonKit

final class D3D12RoutingTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testRoutingIsOpenOnlyWhenNothingElseDecidedTheBackend() {
        XCTAssertTrue(D3D12Routing.isUndecided(env: [:]))
        XCTAssertFalse(D3D12Routing.isUndecided(env: ["GLUON_D3D11": "dxmt"]))
        XCTAssertFalse(D3D12Routing.isUndecided(env: ["GLUON_NO_QUIRKS": "1"]))
        XCTAssertTrue(D3D12Routing.isUndecided(env: ["GLUON_D3D11": ""]))
    }

    /// What the launcher does in turn: decide before the runtime is chosen, then apply it to the environment.
    @discardableResult
    private func decideAndApply(_ c: Context, _ env: inout [String: String], args: [String], ops: Ops)
        -> D3D12Routing.Outcome {
        let outcome = D3D12Routing.decide(env: env, args: args, cacheDir: c.cacheDir, ops: ops)
        D3D12Routing.apply(outcome, variant: c.variant, env: &env, ops: ops)
        return outcome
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
        let outcome = decideAndApply(c, &env, args: [exe], ops: testOps(dryRun: true, stderr: { msgs.append($0) }))
        XCTAssertEqual(outcome, .routed(.installFile("Engine/d3d12core.dll")))
        XCTAssertEqual(env["GLUON_D3D11"], "d3dmetal")
        XCTAssertEqual(msgs, ["gluon: D3D12 title detected (Engine/d3d12core.dll), using D3DMetal dxgi\n"])
    }

    func testAnExportedBackendOrTheSwitchOrAMissingProgramRoutesNothing() {
        let exe = d3d12Game()
        let c = makeContext(tmp, ["SteamAppId": "7"])
        let ops = testOps(dryRun: true, stderr: { _ in })
        var exported = c.env.merging(["GLUON_D3D11": "dxmt"]) { a, _ in a }
        XCTAssertEqual(decideAndApply(c, &exported, args: [exe], ops: ops), .notRouted)
        XCTAssertEqual(exported["GLUON_D3D11"], "dxmt")
        var off = c.env.merging(["GLUON_NO_QUIRKS": "1"]) { a, _ in a }
        XCTAssertEqual(decideAndApply(c, &off, args: [exe], ops: ops), .notRouted)
        XCTAssertNil(off["GLUON_D3D11"])
        var env = c.env
        XCTAssertEqual(decideAndApply(c, &env, args: [FileSystem.join(tmp, "none.exe")], ops: ops), .notRouted)
        XCTAssertEqual(decideAndApply(c, &env, args: [], ops: ops), .notRouted)
        XCTAssertNil(env["GLUON_D3D11"])
    }

    func testAGameThatLooksLikeD3D11IsNotRouted() {
        let exe = FileSystem.join(tmp, "steam/steamapps/common/H/h.exe")
        write(exe)
        let c = makeContext(tmp, ["SteamAppId": "8"])
        var env = c.env
        XCTAssertEqual(decideAndApply(c, &env, args: [exe], ops: testOps(dryRun: true, stderr: { _ in })), .notRouted)
    }

    func testATableDefaultIsNotOverriddenByDetection() {
        let exe = d3d12Game()
        let c = makeContext(tmp, ["SteamAppId": "7"])
        var env = c.env.merging(["GLUON_D3D11": "d3dmetal"]) { a, _ in a }
        XCTAssertEqual(decideAndApply(c, &env, args: [exe], ops: testOps(dryRun: true, stderr: { _ in })), .preset)
    }

    func testAnExportedOrTableD3DMetalBackendIsAGameThatNeedsD3D12() {
        let ops = testOps(dryRun: true, stderr: { _ in })
        let cache = FileSystem.join(tmp, "cache")
        func decide(_ env: [String: String]) -> D3D12Routing.Outcome {
            D3D12Routing.decide(env: env, args: [FileSystem.join(tmp, "none.exe")], cacheDir: cache, ops: ops)
        }
        XCTAssertEqual(decide(["GLUON_D3D11": "D3DMetal"]), .preset)
        XCTAssertEqual(decide(["SteamAppId": "990080"]), .preset, "the per-game table sets it")
        XCTAssertEqual(decide(["SteamAppId": "990080", "GLUON_NO_QUIRKS": "1"]), .notRouted)
        XCTAssertEqual(decide(["GLUON_D3D11": "dxmt"]), .notRouted)
        XCTAssertEqual(D3D12Routing.Outcome.routed(.launchArgument("-dx12")).requirement,
                       .direct3D12, "the run asks for Direct3D 12")
        XCTAssertEqual(D3D12Routing.Outcome.routed(.installFile("x")).requirement,
                       RuntimeRequirement.none, "the install may also run another Direct3D version")
        XCTAssertEqual(D3D12Routing.Outcome.preset.requirement, .d3dMetal, "set by name, so D3DMetal itself")
        XCTAssertEqual(D3D12Routing.Outcome.notRouted.requirement, RuntimeRequirement.none)
    }

    func testWhatRunsBesideTheGameFollowsItsLastStart() {
        func follow(_ requirement: RuntimeRequirement, _ uses: Bool?, appId: String = "7") -> D3D12Routing.Outcome {
            var game = GameState()
            game.requirement = requirement
            game.usesD3DMetal = uses
            return D3D12Routing.follow(game, env: ["SteamAppId": appId])
        }
        XCTAssertEqual(follow(.none, true), .recorded(.none, usesD3DMetal: true))
        XCTAssertEqual(follow(.none, nil), .recorded(.none, usesD3DMetal: false))
        XCTAssertEqual(follow(.direct3D12, nil), .recorded(.direct3D12, usesD3DMetal: true))
        XCTAssertEqual(follow(.d3dMetal, nil), .recorded(.d3dMetal, usesD3DMetal: true))
        XCTAssertEqual(follow(.none, nil, appId: "990080"), .preset, "the per-game table sets it")
        XCTAssertEqual(follow(.none, false, appId: "990080"), .recorded(.none, usesD3DMetal: false),
                       "the launch options of that start kept D3DMetal off")
        let started = D3D12Routing.Outcome.recorded(.none, usesD3DMetal: true)

        var env: [String: String] = [:]
        var notices: [String] = []
        let ops = testOps(stderr: { notices.append($0) })
        D3D12Routing.apply(started, variant: .arm64, env: &env, ops: ops)
        XCTAssertEqual(env, [:], "a runtime without D3DMetal keeps its own backends")
        D3D12Routing.apply(started, variant: .cx, env: &env, ops: ops)
        XCTAssertEqual(env, ["GLUON_D3D11": "d3dmetal"])
        XCTAssertEqual(notices, ["gluon: using D3DMetal dxgi, as the game's last start did\n"])
    }

    func testTheDecisionNeedsNoRuntimeAndChangesNoEnvironment() {
        let exe = d3d12Game()
        let env = ["SteamAppId": "7", "HOME": FileSystem.join(tmp, "home")]
        XCTAssertEqual(D3D12Routing.decide(env: env, args: [exe], cacheDir: Context.cacheDir(env: env),
                                           ops: testOps(dryRun: true, stderr: { _ in })),
                       .routed(.installFile("Engine/d3d12core.dll")))
        XCTAssertEqual(env.count, 2)
    }

    // MARK: D3D12 requested on the game's command line

    /// A game without D3D12 files whose launch option asks for it (Deep Rock Galactic: `-dx12`).
    private func route(args: [String], env extra: [String: String] = [:], files: [String] = [])
        -> (outcome: D3D12Routing.Outcome, env: [String: String], messages: [String]) {
        let root = FileSystem.join(tmp, "steam/steamapps/common/G")
        let exe = FileSystem.join(root, "g.exe")
        write(exe)
        for file in files { write(FileSystem.join(root, file)) }
        let c = makeContext(tmp, ["SteamAppId": "7"].merging(extra) { _, new in new })
        var messages: [String] = []
        var env = c.env
        let outcome = decideAndApply(c, &env, args: [exe] + args, ops: testOps(stderr: { messages.append($0) }))
        return (outcome, env, messages)
    }

    func testDx12LaunchArgumentRoutesToD3DMetalAndNamesTheArgument() {
        let run = route(args: ["-nohmd", "-dx12"])
        XCTAssertEqual(run.outcome, .routed(.launchArgument("-dx12")))
        XCTAssertEqual(run.env["GLUON_D3D11"], "d3dmetal")
        XCTAssertEqual(run.messages, ["gluon: D3D12 title detected (launch argument -dx12), using D3DMetal dxgi\n"])
    }

    func testDx11LaunchArgumentKeepsTheDefaultEvenWithD3D12Files() {
        let run = route(args: ["-dx11"], files: ["Engine/d3d12core.dll"])
        XCTAssertEqual(run.outcome, .notRouted)
        XCTAssertNil(run.env["GLUON_D3D11"])
        XCTAssertEqual(run.messages, [])
    }

    func testWithoutRendererArgumentsFilesDecide() {
        XCTAssertEqual(route(args: ["-nohmd"]).outcome, .notRouted)
        XCTAssertEqual(route(args: ["-nohmd"], files: ["Engine/d3d12core.dll"]).env["GLUON_D3D11"], "d3dmetal")
    }

    func testExportedBackendAndNoQuirksBeatTheLaunchArgument() {
        XCTAssertEqual(route(args: ["-dx12"], env: ["GLUON_D3D11": "dxmt"]).env["GLUON_D3D11"], "dxmt")
        XCTAssertNil(route(args: ["-dx12"], env: ["GLUON_NO_QUIRKS": "1"]).env["GLUON_D3D11"])
    }

    func testLaunchArgumentIsNotRememberedForTheNextLaunch() {
        // the same app id runs DirectX 12 and DirectX 11 from different launch options
        let root = FileSystem.join(tmp, "steam/steamapps/common/G")
        let exe = FileSystem.join(root, "g.exe")
        write(exe)
        let c = makeContext(tmp, ["SteamAppId": "7"])
        for (args, expected) in [(["-dx12"], "d3dmetal"), ([], nil), (["-dx12"], "d3dmetal")] as [([String], String?)] {
            var env = c.env
            decideAndApply(c, &env, args: [exe] + args, ops: testOps(stderr: { _ in }))
            XCTAssertEqual(env["GLUON_D3D11"], expected)
        }
    }

    func testDx12RoutesEvenWhenTheProgramIsNotOnDisk() {
        // the arguments decide before any file is read; without a switch a missing program routes nothing
        let c = makeContext(tmp, ["SteamAppId": "7"])
        var env = c.env
        let missing = FileSystem.join(tmp, "none.exe")
        XCTAssertEqual(decideAndApply(c, &env, args: [missing, "-dx12"], ops: testOps(stderr: { _ in })),
                       .routed(.launchArgument("-dx12")))
        XCTAssertEqual(env["GLUON_D3D11"], "d3dmetal")
    }

    func testDx12WritesNoCacheFile() {
        let run = route(args: ["-dx12"])
        XCTAssertEqual(run.outcome, .routed(.launchArgument("-dx12")))
        XCTAssertFalse(FileSystem.exists(FileSystem.join(makeContext(tmp, [:]).cacheDir, "d3d12/7.json")))
    }

    func testACachedFileScanDoesNotOverrideADx11Launch() {
        let files = ["Engine/d3d12core.dll"]
        XCTAssertEqual(route(args: [], files: files).outcome,
                       .routed(.installFile("Engine/d3d12core.dll")))
        XCTAssertTrue(FileSystem.exists(FileSystem.join(makeContext(tmp, [:]).cacheDir, "d3d12/7.json")))
        let dx11 = route(args: ["-dx11"], files: files)
        XCTAssertEqual(dx11.outcome, .notRouted)
        XCTAssertNil(dx11.env["GLUON_D3D11"])
    }

    func testAGameFoundByItsFilesOnArm64KeepsThatRuntimesBackendsAndPrintsNothing() {
        let exe = d3d12Game()
        let c = makeContext(tmp, ["SteamAppId": "7"], variant: .arm64)
        var msgs: [String] = []
        var env = c.env
        let outcome = decideAndApply(c, &env, args: [exe], ops: testOps(dryRun: true, stderr: { msgs.append($0) }))
        XCTAssertEqual(outcome, .routed(.installFile("Engine/d3d12core.dll")))
        XCTAssertNil(env["GLUON_D3D11"])
        XCTAssertEqual(msgs, [])
    }

    /// Sniper Elite 4: its launcher sits next to a DX12 build and offers DX11 too. The DX12 file routes it to D3DMetal
    /// where a runtime has it, but must not keep its quirk's arm64 runtime (ADR 0056) from running it on DX11.
    func testADualDirect3DInstallKeepsTheQuirksRuntime() throws {
        let root = FileSystem.join(tmp, "steam/steamapps/common/Sniper Elite 4")
        let launcher = FileSystem.join(root, "Launcher/SniperElite4.exe")
        write(launcher); write(FileSystem.join(root, "bin/SniperElite4_DX12.exe"))
        let env = ["SteamAppId": "312660", "HOME": FileSystem.join(tmp, "home")]
        let ops = testOps(dryRun: true, stderr: { _ in })
        let outcome = D3D12Routing.decide(env: env, args: [launcher], cacheDir: Context.cacheDir(env: env), ops: ops)
        guard case .routed(.installFile) = outcome else { return XCTFail("not routed by files: \(outcome)") }
        let resolution = try VariantResolver.resolve(env: env, appSupport: FileSystem.join(tmp, "support"),
                                                     requirement: outcome.requirement, ops: ops)
        XCTAssertEqual(resolution.variant, .arm64)
        XCTAssertEqual(resolution.source, .quirk)
    }
}
