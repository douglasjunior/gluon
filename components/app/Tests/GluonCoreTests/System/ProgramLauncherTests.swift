import XCTest
import GluonKit
@testable import GluonCore

final class ProgramLauncherTests: XCTestCase {
    private var root: URL!
    private var tool: URL { root.appendingPathComponent("tool") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-launcher-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tool, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private var launcher: ProgramLauncher { ProgramLauncher(toolDir: tool, appSupport: root.appendingPathComponent("support")) }

    private func installFakeLauncher(_ script: String) throws {
        let file = tool.appendingPathComponent("gluon")
        try ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    func testTheLauncherGetsTheVerbTheFileAndGamesVariablesAndNothingOfTheAppsKnobs() async throws {
        let out = root.appendingPathComponent("seen")
        try installFakeLauncher("""
        echo "$@" > '\(out.path)'
        env | grep -E '^(SteamAppId|STEAM_COMPAT_[A-Z_]*|GLUON_VARIANT|GLUON_RUNTIME_ROOT|DYLD_[A-Z_]*)=' \
          >> '\(out.path)'
        """)
        setenv("GLUON_VARIANT", "cx", 1)
        setenv("GLUON_RUNTIME_ROOT", "/nowhere", 1)
        setenv("DYLD_PRINT_LIBRARIES", "1", 1)
        defer { unsetenv("GLUON_VARIANT"); unsetenv("GLUON_RUNTIME_ROOT"); unsetenv("DYLD_PRINT_LIBRARIES") }
        let installation = GameInstallation(appId: "7", library: URL(fileURLWithPath: "/L"), installDir: "Game")
        let environment = ProgramLauncher.environment(for: installation, steamClientDir: URL(fileURLWithPath: "/S"))
        let outcome = await launcher.start(URL(fileURLWithPath: "/p/a.lnk"), environment: environment)
        guard case .exited(let status, _, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(status, 0)
        let lines = try String(contentsOf: out, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "runprogram /p/a.lnk")
        XCTAssertEqual(Set(lines.dropFirst()), ["SteamAppId=7", "STEAM_COMPAT_DATA_PATH=/L/steamapps/compatdata/7",
                                                "STEAM_COMPAT_INSTALL_PATH=/L/steamapps/common/Game",
                                                "STEAM_COMPAT_CLIENT_INSTALL_PATH=/S"])
    }

    func testAnEarlyErrorKeepsTheLastLinesForTheFailureSheet() async throws {
        try installFakeLauncher("echo 'gluon: first'; echo 'gluon: busy' >&2; exit 1")
        let outcome = await launcher.start(URL(fileURLWithPath: "/p/a.lnk"), environment: [:])
        guard case .exited(let status, let seconds, let tail) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(status, 1)
        XCTAssertLessThan(seconds, ProgramFailure.startWindow)
        XCTAssertEqual(tail.last, "gluon: busy")
        XCTAssertNotNil(ProgramFailure.of(outcome, title: "A"))
    }

    func testAMissingToolIsACouldNotStart() async {
        let outcome = await launcher.start(URL(fileURLWithPath: "/p/a.lnk"), environment: [:])
        guard case .couldNotStart(let reason) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(reason.contains(tool.appendingPathComponent("gluon").path), reason)
    }

    func testTheLogIsTheLaunchersProgramLog() {
        XCTAssertEqual(launcher.logFile.lastPathComponent, "last-program.log")
    }
}
