import XCTest
@testable import GluonKit

final class WineSettingsTests: XCTestCase {
    func testEmulatedModesetIsAnX11DriverOptionWineReadsAsTrue() {
        XCTAssertEqual(WineSettings.emulateModeset,
                       RegistryValue(key: #"HKCU\Software\Wine\X11 Driver"#, name: "EmulateModeset",
                                     type: "REG_SZ", data: "Y"))
    }

    func testCrashDialogIsTurnedOffInWineDbg() {
        XCTAssertEqual(WineSettings.noCrashDialog,
                       RegistryValue(key: #"HKCU\Software\Wine\WineDbg"#, name: "ShowCrashDialog",
                                     type: "REG_DWORD", data: "0"))
    }

    func testEveryPrefixGetsBothSettings() {
        XCTAssertEqual(WineSettings.all, [WineSettings.emulateModeset, WineSettings.noCrashDialog])
    }

    func testUserRegLineMatchesHowWineSavesTheValue() {
        XCTAssertEqual(WineSettings.emulateModeset.userRegLine, #""EmulateModeset"="Y""#)
        XCTAssertEqual(WineSettings.noCrashDialog.userRegLine, #""ShowCrashDialog"=dword:00000000"#)
    }

    func testOnlyMissingSettingsAreWrittenAndWrongValuesAreReset() {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let prefix = FileSystem.join(tmp, "pfx")
        let fresh = Ops(dryRun: true, stderr: { _ in })
        WineSettings.ensure(wine: ["w"], env: [:], prefix: prefix, ops: fresh)
        XCTAssertEqual(fresh.actions, WineSettings.all.map { "exec " + $0.addCommand(wine: ["w"]).joined(separator: " ") })

        write(FileSystem.join(prefix, "user.reg"),
              "[Software\\\\Wine\\\\X11 Driver] 1\n\"EmulateModeset\"=\"Y\"\n"
                  + "[Software\\\\Wine\\\\WineDbg] 1\n\"ShowCrashDialog\"=dword:00000000\n")
        let complete = Ops(dryRun: true, stderr: { _ in })
        WineSettings.ensure(wine: ["w"], env: [:], prefix: prefix, ops: complete)
        XCTAssertTrue(complete.actions.isEmpty)

        write(FileSystem.join(prefix, "user.reg"),
              "[Software\\\\Wine\\\\X11 Driver] 1\n\"EmulateModeset\"=\"N\"\n"
                  + "[Software\\\\Wine\\\\WineDbg] 1\n\"ShowCrashDialog\"=dword:00000000\n")
        let reset = Ops(dryRun: true, stderr: { _ in })
        WineSettings.ensure(wine: ["w"], env: [:], prefix: prefix, ops: reset)
        XCTAssertEqual(reset.actions,
                       ["exec " + WineSettings.emulateModeset.addCommand(wine: ["w"]).joined(separator: " ")])
    }

    func testPrepareAppliesTheSettingsToEveryPrefix() throws {
        let tmp = makeTemp()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let ops = Ops(dryRun: true, stderr: { _ in })
        let req = PrefixSetup.Request(ctx: makeContext(tmp), env: [:], wine: ["w"],
                                      prefix: FileSystem.join(tmp, "pfx"),
                                      backends: Backends(d3d9: .wined3d, d3d11: .wined3d, d3d12: .vkd3d))
        try PrefixSetup.prepare(req, ops: ops)
        XCTAssertTrue(ops.actions.contains { $0.contains("EmulateModeset") })
        XCTAssertTrue(ops.actions.contains { $0.contains("ShowCrashDialog") })
    }
}
