import XCTest
@testable import GluonKit

final class WineSettingsTests: XCTestCase {
    func testEmulatedModesetIsAnX11DriverOptionWineReadsAsTrue() {
        XCTAssertEqual(WineSettings.emulateModeset,
                       RegistryValue(key: #"HKCU\Software\Wine\X11 Driver"#, name: "EmulateModeset",
                                     type: "REG_SZ", data: "Y"))
    }

    func testEmulatedModesetIsWrittenOnceAndSurvivesWineUpdates() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let prefix = FileSystem.join(tmp, "pfx")
        let first = Ops(dryRun: true, stderr: { _ in })
        WineSettings.ensure(wine: ["w"], env: [:], prefix: prefix, ops: first)
        XCTAssertEqual(first.actions, ["exec " + WineSettings.emulateModeset.addCommand(wine: ["w"]).joined(separator: " ")])

        write(FileSystem.join(prefix, "user.reg"),
              "[Software\\\\Wine\\\\X11 Driver] 1\n\"EmulateModeset\"=\"Y\"\n")
        let second = Ops(dryRun: true, stderr: { _ in })
        WineSettings.ensure(wine: ["w"], env: [:], prefix: prefix, ops: second)
        XCTAssertTrue(second.actions.isEmpty)

        write(FileSystem.join(prefix, "user.reg"), "[Software\\\\Wine\\\\X11 Driver] 1\n\"EmulateModeset\"=\"N\"\n")
        let reset = Ops(dryRun: true, stderr: { _ in })
        WineSettings.ensure(wine: ["w"], env: [:], prefix: prefix, ops: reset)
        XCTAssertEqual(reset.actions.count, 1)
    }

    func testPrepareAppliesTheSettingToEveryPrefix() throws {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let ops = Ops(dryRun: true, stderr: { _ in })
        let req = PrefixSetup.Request(ctx: makeContext(tmp), env: [:], wine: ["w"],
                                      prefix: FileSystem.join(tmp, "pfx"),
                                      backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .vkd3d))
        try PrefixSetup.prepare(req, ops: ops)
        XCTAssertTrue(ops.actions.contains { $0.contains("EmulateModeset") })
    }
}
