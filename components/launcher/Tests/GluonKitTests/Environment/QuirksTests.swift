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
        let r = Quirks.replaceExe(env: ["SteamAppId": "292030"], args: [launcher, "-a", "b c"], ops: testOps(stderr: { msg += $0 }))!
        XCTAssertEqual(r.args, [FileSystem.join(g, "bin/x64_dx12/witcher3.exe"), "-a", "b c"])
        XCTAssertEqual(r.cwd, FileSystem.join(g, "bin/x64_dx12"))
        XCTAssertTrue(msg.hasPrefix("gluon: exe_replace "))
        XCTAssertNil(Quirks.replaceExe(env: ["SteamAppId": "1"], args: [launcher], ops: testOps(stderr: { _ in })))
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

    func testApplyDefaultsFillsOnlyUnsetVariablesAndHonorsTheSwitch() {
        var env = ["SteamAppId": "292030"]
        Quirks.applyDefaults(env: &env)
        XCTAssertEqual(env["GLUON_D3D11"], "d3dmetal")
        var exported = ["SteamAppId": "292030", "GLUON_D3D11": "dxmt"]
        Quirks.applyDefaults(env: &exported)
        XCTAssertEqual(exported["GLUON_D3D11"], "dxmt")
        var off = ["SteamAppId": "292030", "GLUON_NO_QUIRKS": "1"]
        Quirks.applyDefaults(env: &off)
        XCTAssertNil(off["GLUON_D3D11"])
    }

    func testSniperElite4RunsOnArm64UnlessQuirksAreOff() {
        XCTAssertEqual(Quirks.variant(for: "312660", env: [:]), .arm64)
        XCTAssertNil(Quirks.variant(for: "312660", env: ["GLUON_NO_QUIRKS": "1"]))
        XCTAssertNil(Quirks.variant(for: "292030", env: [:]))
    }

    func testGTAVRunsOnArm64TheOnlyRuntimeItIsValidatedOn() {
        XCTAssertEqual(Quirks.variant(for: "271590", env: [:]), .arm64)
        XCTAssertNil(Quirks.variant(for: "271590", env: ["GLUON_NO_QUIRKS": "1"]))
    }

    func testFexConfigIsWrittenForTheGameAndFexIsPointedAtIt() throws {
        let ctx = makeContext(tmp, variant: .arm64)
        var env = ["SteamAppId": "271590"]
        Quirks.applyFexConfig(ctx: ctx, env: &env, ops: testOps(stderr: { _ in }))
        let dir = FileSystem.join(ctx.cacheDir, "fex", "271590")
        XCTAssertEqual(env["FEX_APP_CONFIG_LOCATION"], FileSystem.windowsPath(of: dir) + "\\")
        XCTAssertEqual(String(decoding: FileSystem.readBytes(FileSystem.join(dir, "AppConfig/GTA5.exe.json")) ?? [], as: UTF8.self),
                       try FexAppConfig(options: ["SMCChecks": "none"]).json())
    }

    func testTheFexAppConfigFolderHoldsOnlyWhatTheTableSays() {
        let ctx = makeContext(tmp, variant: .arm64)
        for appId in ["271590", "424242"] {
            let folder = FileSystem.join(ctx.cacheDir, "fex", appId, "AppConfig")
            write(FileSystem.join(folder, "Removed.exe.json"), "{}")
            var env = ["SteamAppId": appId]
            let dry = testOps(dryRun: true, stderr: { _ in })
            Quirks.applyFexConfig(ctx: ctx, env: &env, ops: dry)
            XCTAssertTrue(dry.actions.contains("unlink \(folder)/Removed.exe.json"), "\(dry.actions)")
            env["FEX_APP_CONFIG_LOCATION"] = nil
            Quirks.applyFexConfig(ctx: ctx, env: &env, ops: testOps(stderr: { _ in }))
            XCTAssertEqual(try FileSystem.directoryEntries(folder).sorted(),
                           appId == "271590" ? ["GTA5.exe.json"] : [], appId)
        }
    }

    func testFexConfigNeedsFexAQuirkAndNoChoiceOfTheUser() {
        let ops = testOps(stderr: { _ in })
        var cx = ["SteamAppId": "271590"]
        Quirks.applyFexConfig(ctx: makeContext(tmp, variant: .cx), env: &cx, ops: ops)
        XCTAssertNil(cx["FEX_APP_CONFIG_LOCATION"])
        var other = ["SteamAppId": "424242"]
        Quirks.applyFexConfig(ctx: makeContext(tmp, variant: .arm64), env: &other, ops: ops)
        XCTAssertNil(other["FEX_APP_CONFIG_LOCATION"])
        var off = ["SteamAppId": "271590", "GLUON_NO_QUIRKS": "1"]
        Quirks.applyFexConfig(ctx: makeContext(tmp, variant: .arm64), env: &off, ops: ops)
        XCTAssertNil(off["FEX_APP_CONFIG_LOCATION"])
        var exported = ["SteamAppId": "271590", "FEX_APP_CONFIG_LOCATION": #"Z:\mine\"#]
        Quirks.applyFexConfig(ctx: makeContext(tmp, variant: .arm64), env: &exported, ops: ops)
        XCTAssertEqual(exported["FEX_APP_CONFIG_LOCATION"], #"Z:\mine\"#)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(makeContext(tmp).cacheDir, "fex")))
    }

    func testAGameGetsItsQuirkSwitchesUnlessTheUserPassedThemOrQuirksAreOff() {
        XCTAssertEqual(Quirks.extraArguments(for: "271590", args: ["/g/PlayGTAV.exe"], env: [:]), ["-nobattleye"])
        XCTAssertEqual(Quirks.extraArguments(for: "271590", args: ["/g/PlayGTAV.exe", "-windowed"], env: [:]),
                       ["-nobattleye"])
        XCTAssertEqual(Quirks.extraArguments(for: "271590", args: ["/g/PlayGTAV.exe", "-NoBattlEye"], env: [:]), [],
                       "the user's own switch counts, in any case")
        XCTAssertEqual(Quirks.extraArguments(for: "271590", args: ["/g/PlayGTAV.exe"],
                                             env: ["GLUON_NO_QUIRKS": "1"]), [])
        XCTAssertEqual(Quirks.extraArguments(for: "1", args: ["/g/a.exe"], env: [:]), [])
    }

    func testTheProgramItselfIsNotASwitch() {
        XCTAssertEqual(Quirks.extraArguments(for: "271590", args: ["-nobattleye"], env: [:]), ["-nobattleye"])
    }
}
