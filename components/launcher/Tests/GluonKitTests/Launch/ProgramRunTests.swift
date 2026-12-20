import XCTest
@testable import GluonKit

final class ProgramRunTests: XCTestCase {
    func testTheEnvironmentIsWhatSteamGivesAGame() {
        XCTAssertEqual(ProgramRun.environment(appId: "271590", compatData: "/L/compatdata/271590",
                                              installPath: "/L/common/GTA V"),
                       ["SteamAppId": "271590", "SteamGameId": "271590",
                        "STEAM_COMPAT_DATA_PATH": "/L/compatdata/271590",
                        "STEAM_COMPAT_INSTALL_PATH": "/L/common/GTA V"])
    }

    func testTheSteamClientFolderIsGivenOnlyWhenItIsNotTheDefault() {
        let env = ProgramRun.environment(appId: "1", compatData: "/c", installPath: "/i", steamClientDir: "/S")
        XCTAssertEqual(env["STEAM_COMPAT_CLIENT_INSTALL_PATH"], "/S")
    }

    func testTheAppPassesOnNeitherTheRuntimeKnobsNorTheLoadersVariables() {
        XCTAssertFalse(ProgramRun.isInherited("GLUON_RUNTIME_ROOT"))
        XCTAssertFalse(ProgramRun.isInherited("GLUON_VARIANT"))
        XCTAssertFalse(ProgramRun.isInherited("DYLD_INSERT_LIBRARIES"))
        XCTAssertFalse(ProgramRun.isInherited("DYLD_FALLBACK_LIBRARY_PATH"))
        XCTAssertTrue(ProgramRun.isInherited("GLUON_APP_SUPPORT"))
        XCTAssertTrue(ProgramRun.isInherited("HOME"))
    }

    func testTheLogIsBesideTheGamesAndNamedForTheProgram() {
        XCTAssertEqual(ProgramRun.logPath(appSupport: "/S"), "/S/last-program.log")
    }
}
