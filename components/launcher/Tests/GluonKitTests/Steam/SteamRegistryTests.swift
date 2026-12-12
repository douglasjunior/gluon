import XCTest
@testable import GluonKit

final class SteamRegistryTests: XCTestCase {
    private let steamKey = #"HKCU\Software\Valve\Steam"#

    func testRegAddCommandLine() {
        let value = SteamRegistry.Value(key: steamKey, name: "SteamPath", type: "REG_SZ", data: #"Z:\s"#)
        XCTAssertEqual(SteamRegistry.regAddCommand(value, wine: ["wine"]),
                       ["wine", "reg", "add", steamKey, "/v", "SteamPath", "/t", "REG_SZ", "/d", #"Z:\s"#, "/f"])
    }

    func testSteamPathValuesUseTheWindowsFormOfTheHostPath() {
        let win = SteamRegistry.windowsPath(of: "/Users/u/Library/Steam")
        XCTAssertEqual(win, #"Z:\Users\u\Library\Steam"#)
        let values = SteamRegistry.steamPathValues(windowsSteamPath: win)
        XCTAssertEqual(values.map(\.name), ["SteamPath", "SteamExe", "InstallPath", "InstallPath"])
        XCTAssertEqual(values[1].data, win + #"\steam.exe"#)
    }

    func testTheSteamPathIsWrittenWhenUserRegLacksIt() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let ops = Ops(dryRun: true, stderr: { _ in })
        SteamRegistry.ensureSteamPath(ctx: makeContext(tmp), wine: ["w"], env: [:],
                                      prefix: FileSystem.join(tmp, "pfx"), ops: ops)
        XCTAssertEqual(ops.actions.count, 4)
    }
}
