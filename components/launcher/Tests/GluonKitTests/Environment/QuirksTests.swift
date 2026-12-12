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
        // Gotham Knights is D3D12-only, with no D3D12 file name or loose UE config for detection to see.
        XCTAssertEqual(Quirks.envDefaults(for: "1496790", env: [:]), ["GLUON_D3D11": "d3dmetal"])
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
}
