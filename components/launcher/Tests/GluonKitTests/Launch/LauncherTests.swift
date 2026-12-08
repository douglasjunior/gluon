import XCTest
@testable import GluonKit

final class LauncherTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testVerbsAndUsage() {
        let c = makeContext(tmp)
        var out: [String] = []
        let ops = Ops(dryRun: true, stderr: { out.append($0) })
        XCTAssertEqual(Launcher.main(argv: ["gluon"], ctx: c, ops: ops), 2)
        XCTAssertTrue(out.last!.contains("waitforexitandrun"))
        XCTAssertEqual(Launcher.main(argv: ["gluon", "frobnicate", "a"], ctx: c, ops: ops), 2)
        XCTAssertEqual(out.last, "gluon: unknown verb frobnicate\n")
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getcompatpath", "/x y"], ctx: c, ops: ops), 0)
        XCTAssertEqual(Launcher.main(argv: ["gluon", "getnativepath", "C:\\x"], ctx: c, ops: ops), 0)
    }

    func testDryRunNeverTouchesTheFilesystem() {
        let prefix = FileSystem.join(tmp, "cd/pfx")
        let c = makeContext(tmp, ["SteamAppId": "5", "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")])
        let ops = Ops(dryRun: true, stderr: { _ in })
        let rc = Launcher.main(argv: ["gluon", "run", "/nonexistent.exe"], ctx: c, ops: ops)
        XCTAssertEqual(rc, 0)
        XCTAssertFalse(FileSystem.exists(prefix))
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "home")))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("mkdir -p") && $0.hasSuffix("cd/pfx") })
        XCTAssertTrue(ops.actions.contains { $0.contains("wineboot -u") })
    }

    func testVerbParsing() {
        XCTAssertEqual(Verb(rawValue: "waitforexitandrun"), .waitForExitAndRun)
        XCTAssertEqual(Verb(rawValue: "runinprefix"), .runInPrefix)
        XCTAssertNil(Verb(rawValue: "Run"))
        XCTAssertTrue(Verb.getCompatPath.isPathQuery)
        XCTAssertTrue(Verb.getNativePath.isPathQuery)
        XCTAssertFalse(Verb.run.isPathQuery)
    }

    func testWineCommandWrapsRosettaAndReappliesDyld() {
        let env = ["DYLD_FALLBACK_LIBRARY_PATH": "/l:", "OTHER": "x"]
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, arch: nil),
                       ["/usr/bin/arch", "-x86_64", "/usr/bin/env", "DYLD_FALLBACK_LIBRARY_PATH=/l:", "/rt/bin/wine"])
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, arch: "rosetta").count, 5)
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, arch: "fex"), ["/rt/bin/wine"])
    }

    func testBridgedCommandOnlyWhenTheBridgeExists() {
        XCTAssertEqual(WineCommand.bridged(wine: ["w"], bridge: "b.exe", args: ["g.exe", "-x"]),
                       ["w", "b.exe", "g.exe", "-x"])
        XCTAssertEqual(WineCommand.bridged(wine: ["w"], bridge: nil, args: ["g.exe"]), ["w", "g.exe"])
    }

    func testDryRunReportShowsOnlyRelevantKeysInByteOrder() {
        let text = DryRunReport.render(env: ["WINEPREFIX": "/p", "HOME": "/h", "GLUON_LOG": "1", "VK_X": "v"],
                                       cmd: ["wine", "a b"], cwd: nil, log: nil, actions: ["mkdir -p /p"])
        XCTAssertEqual(text, """
            == env ==
            GLUON_LOG=1
            VK_X=v
            WINEPREFIX=/p
            == cmd ==
            wine
            a b
            == cwd ==
            (inherit)
            == log ==
            (none)
            == actions ==
            mkdir -p /p

            """)
        let withCwd = DryRunReport.render(env: [:], cmd: [], cwd: "/w", log: "/l", actions: [])
        XCTAssertTrue(withCwd.contains("== cwd ==\n/w\n"))
    }

    func testLastRunLogHonorsGluonAppSupport() {
        let sup = FileSystem.join(tmp, "custom-support")
        let c = makeContext(tmp, ["GLUON_APP_SUPPORT": sup])
        var actions: [String] = []
        let ops = Ops(dryRun: true, stderr: { _ in })
        XCTAssertEqual(Launcher.main(argv: ["gluon", "waitforexitandrun", "/game.exe"], ctx: c, ops: ops), 0)
        actions = ops.actions
        XCTAssertTrue(actions.contains { $0 == "mkdir -p \(sup)" })
    }
}
