import Foundation
@testable import GluonCore

/// The macOS every test runs on unless it names another: new enough for every runtime, so no test depends on the Mac
/// that runs it.
let testMacOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

func testFlow(_ setup: SteamSetup, autoYes: Bool = true, confirm: @escaping (String) -> Bool = { _ in false },
              openGptkPage: @escaping () async -> Void = {}) -> SetupFlow {
    SetupFlow(setup, autoYes: autoYes, confirm: confirm, openGptkPage: openGptkPage, macOS: testMacOS)
}

func testInstaller(paths: Paths) -> RuntimeInstaller {
    var installer = RuntimeInstaller(paths: paths)
    installer.macOS = testMacOS
    installer.freeSpace = { _ in Int64.max }
    return installer
}

func testCLI(env: [String: String], paths: Paths, steamApp: String = SteamSetup.defaultSteamApp,
             out: @escaping (String) -> Void = { _ in }, err: @escaping (String) -> Void = { _ in },
             readAnswer: @escaping (String) -> String? = { _ in nil }) -> SetupCLI {
    SetupCLI(env: env, paths: paths, steamApp: steamApp, out: out, err: err, readAnswer: readAnswer, macOS: testMacOS)
}
