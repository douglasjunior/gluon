import XCTest
@testable import GluonKit

final class QuirksTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testExeReplaceKeepsArgsAndCwd() {
        let g = FileSystem.join(tmp, "Witcher3")
        write(FileSystem.join(g, "REDprelauncher.exe")); write(FileSystem.join(g, "bin/x64_dx12/witcher3.exe"))
        var msg = ""
        let launcher = FileSystem.join(g, "REDprelauncher.exe")
        let r = Quirks.replaceExe(env: ["SteamAppId": "292030"], args: [launcher, "-a", "b c"], stderr: { msg += $0 })!
        XCTAssertEqual(r.args, [FileSystem.join(g, "bin/x64_dx12/witcher3.exe"), "-a", "b c"])
        XCTAssertEqual(r.cwd, FileSystem.join(g, "bin/x64_dx12"))
        XCTAssertTrue(msg.hasPrefix("gluon: exe_replace "))
        XCTAssertNil(Quirks.replaceExe(env: ["SteamAppId": "1"], args: [launcher], stderr: { _ in }))
    }

    func testReplacementCandidatesAreRelativeToTheProgramAndCaseInsensitive() {
        let rules = Quirks.table["292030"]!.exeReplace
        XCTAssertEqual(Quirks.replacementCandidates(rules: rules, program: "/g/REDlauncher.exe"),
                       ["/g/bin/x64_dx12/witcher3.exe", "/g/bin/x64/witcher3.exe"])
        XCTAssertEqual(Quirks.replacementCandidates(rules: rules, program: "C:\\g\\redprelauncher.exe").count, 2)
        XCTAssertEqual(Quirks.replacementCandidates(rules: rules, program: "/g/other.exe"), [])
    }

    func testEnvDefaultsSkipExportedVariablesAndUnknownApps() {
        XCTAssertEqual(Quirks.envDefaults(for: "292030", env: [:]), ["GLUON_D3D11": "d3dmetal"])
        XCTAssertEqual(Quirks.envDefaults(for: "292030", env: ["GLUON_D3D11": "dxmt"]), [:])
        XCTAssertEqual(Quirks.envDefaults(for: "424242", env: [:]), [:])
    }

    func testNoQuirksSwitch() {
        XCTAssertTrue(Quirks.isDisabled(env: ["GLUON_NO_QUIRKS": "1"]))
        XCTAssertFalse(Quirks.isDisabled(env: ["GLUON_NO_QUIRKS": ""]))
        XCTAssertFalse(Quirks.isDisabled(env: ["GLUON_NO_QUIRKS": "0"]))   // a switch is on unless set to 0
        XCTAssertFalse(Quirks.isDisabled(env: [:]))
    }

    func testAutomaticD3D12DetectionSetsD3DMetalUnlessExported() {
        let exe = FileSystem.join(tmp, "steam/steamapps/common/G/g.exe")
        write(exe); write(FileSystem.join(tmp, "steam/steamapps/common/G/Engine/d3d12core.dll"))
        let c = makeContext(tmp, ["SteamAppId": "7"])
        var msgs: [String] = []
        let ops = Ops(dryRun: true, stderr: { msgs.append($0) })
        var env = c.env
        Quirks.apply(ctx: c, env: &env, args: [exe], ops: ops)
        XCTAssertEqual(env["GLUON_D3D11"], "d3dmetal")
        XCTAssertEqual(msgs, ["gluon: D3D12 title detected (Engine/d3d12core.dll), using D3DMetal dxgi\n"])
        var exported = c.env.merging(["GLUON_D3D11": "dxmt"]) { a, _ in a }
        Quirks.apply(ctx: c, env: &exported, args: [exe], ops: ops)
        XCTAssertEqual(exported["GLUON_D3D11"], "dxmt")
    }

    // MARK: D3D12 requested on the game's command line

    /// A game without D3D12 files whose launch option asks for it (Deep Rock Galactic: `-dx12`).
    private func apply(args: [String], env extra: [String: String] = [:], files: [String] = [])
        -> (env: [String: String], messages: [String]) {
        let root = FileSystem.join(tmp, "steam/steamapps/common/G")
        let exe = FileSystem.join(root, "g.exe")
        write(exe)
        for file in files { write(FileSystem.join(root, file)) }
        let c = makeContext(tmp, ["SteamAppId": "7"].merging(extra) { _, new in new })
        var messages: [String] = []
        var env = c.env
        Quirks.apply(ctx: c, env: &env, args: [exe] + args, ops: Ops(stderr: { messages.append($0) }))
        return (env, messages)
    }

    func testDx12LaunchArgumentSelectsD3DMetalDxgi() {
        let run = apply(args: ["-nohmd", "-dx12"])
        XCTAssertEqual(run.env["GLUON_D3D11"], "d3dmetal")
        XCTAssertEqual(run.messages, ["gluon: D3D12 title detected (launch argument -dx12), using D3DMetal dxgi\n"])
    }

    func testDx11LaunchArgumentKeepsTheDefaultEvenWithD3D12Files() {
        let run = apply(args: ["-dx11"], files: ["Engine/d3d12core.dll"])
        XCTAssertNil(run.env["GLUON_D3D11"])
        XCTAssertEqual(run.messages, [])
    }

    func testWithoutRendererArgumentsFilesDecide() {
        XCTAssertNil(apply(args: ["-nohmd"]).env["GLUON_D3D11"])
        XCTAssertEqual(apply(args: ["-nohmd"], files: ["Engine/d3d12core.dll"]).env["GLUON_D3D11"], "d3dmetal")
    }

    func testExportedBackendAndNoQuirksBeatTheLaunchArgument() {
        XCTAssertEqual(apply(args: ["-dx12"], env: ["GLUON_D3D11": "dxmt"]).env["GLUON_D3D11"], "dxmt")
        XCTAssertNil(apply(args: ["-dx12"], env: ["GLUON_NO_QUIRKS": "1"]).env["GLUON_D3D11"])
    }

    func testLaunchArgumentIsNotRememberedForTheNextLaunch() {
        // the same app id runs DirectX 12 and DirectX 11 from different launch options
        let root = FileSystem.join(tmp, "steam/steamapps/common/G")
        let exe = FileSystem.join(root, "g.exe")
        write(exe)
        let c = makeContext(tmp, ["SteamAppId": "7"])
        for (args, expected) in [(["-dx12"], "d3dmetal"), ([], nil), (["-dx12"], "d3dmetal")] as [([String], String?)] {
            var env = c.env
            Quirks.apply(ctx: c, env: &env, args: [exe] + args, ops: Ops(stderr: { _ in }))
            XCTAssertEqual(env["GLUON_D3D11"], expected)
        }
    }
}
