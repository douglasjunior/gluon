import XCTest
@testable import GluonKit

final class SteamRegistryTests: XCTestCase {
    private let steamKey = #"HKCU\Software\Valve\Steam"#

    func testRegAddCommandLine() {
        let value = RegistryValue(key: steamKey, name: "SteamPath", data: .string(#"Z:\s"#))
        XCTAssertEqual(value.addCommand(wine: ["wine"]),
                       ["wine", "reg", "add", steamKey, "/v", "SteamPath", "/t", "REG_SZ", "/d", #"Z:\s"#, "/f"])
    }

    func testDwordIsWrittenAsADecimalNumber() {
        let value = RegistryValue(key: steamKey, name: "pid", data: .dword(4_294_967_295))
        XCTAssertEqual(value.addCommand(wine: ["wine"]),
                       ["wine", "reg", "add", steamKey, "/v", "pid", "/t", "REG_DWORD", "/d", "4294967295", "/f"])
    }

    func testSteamPathValuesUseTheWindowsFormOfTheHostPath() {
        let win = SteamRegistry.windowsPath(of: "/Users/u/Library/Steam")
        XCTAssertEqual(win, #"Z:\Users\u\Library\Steam"#)
        let values = SteamRegistry.steamPathValues(windowsSteamPath: win)
        XCTAssertEqual(values.map(\.name), ["SteamPath", "SteamExe", "InstallPath", "InstallPath"])
        XCTAssertEqual(values[1].data, .string(win + #"\steam.exe"#))
    }

    func testTheSteamPathIsWrittenWhenUserRegLacksIt() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let ops = testOps(dryRun: true, stderr: { _ in })
        SteamRegistry.ensureSteamPath(ctx: makeContext(tmp), wine: ["w"], env: [:],
                                      prefix: FileSystem.join(tmp, "pfx"), ops: ops)
        XCTAssertEqual(ops.actions.count, 4)
    }
}
