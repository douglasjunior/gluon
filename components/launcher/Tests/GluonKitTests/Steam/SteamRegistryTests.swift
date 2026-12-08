import XCTest
@testable import GluonKit

final class SteamRegistryTests: XCTestCase {
    private let steamKey = #"HKCU\Software\Valve\Steam"#

    func testRegAddCommandLine() {
        let value = SteamRegistry.Value(key: steamKey, name: "SteamPath", type: "REG_SZ", data: #"Z:\s"#)
        XCTAssertEqual(SteamRegistry.regAddCommand(value, wine: ["wine"]),
                       ["wine", "reg", "add", steamKey, "/v", "SteamPath", "/t", "REG_SZ", "/d", #"Z:\s"#, "/f"])
    }

    func testActiveProcessValues() {
        let values = SteamRegistry.activeProcessValues
        XCTAssertEqual(values.map(\.name), ["SteamClientDll64", "SteamClientDll", "pid", "ActiveUser", "Universe"])
        XCTAssertTrue(values.allSatisfy { $0.key == steamKey + #"\ActiveProcess"# })
    }

    func testSteamPathValuesUseTheWindowsFormOfTheHostPath() {
        let win = SteamRegistry.windowsPath(of: "/Users/u/Library/Steam")
        XCTAssertEqual(win, #"Z:\Users\u\Library\Steam"#)
        let values = SteamRegistry.steamPathValues(windowsSteamPath: win)
        XCTAssertEqual(values.map(\.name), ["SteamPath", "SteamExe", "InstallPath", "InstallPath"])
        XCTAssertEqual(values[1].data, win + #"\steam.exe"#)
    }

    func testRegistryWritesAreSkippedWhenUserRegAlreadyHasThem() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let ctx = makeContext(tmp)
        let prefix = FileSystem.join(tmp, "pfx")
        let ops = Ops(dryRun: true, stderr: { _ in })
        SteamRegistry.ensureActiveProcess(wine: ["w"], env: [:], prefix: prefix, ops: ops)
        XCTAssertEqual(ops.actions.count, 5)
        write(FileSystem.join(prefix, "user.reg"), "\"SteamClientDll64\"=\"x\"")
        let skipped = Ops(dryRun: true, stderr: { _ in })
        SteamRegistry.ensureActiveProcess(wine: ["w"], env: [:], prefix: prefix, ops: skipped)
        XCTAssertTrue(skipped.actions.isEmpty)
        SteamRegistry.ensureSteamPath(ctx: ctx, wine: ["w"], env: [:], prefix: prefix, ops: skipped)
        XCTAssertEqual(skipped.actions.count, 4)
    }
}
