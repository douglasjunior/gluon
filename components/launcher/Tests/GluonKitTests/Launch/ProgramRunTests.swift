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

    func testTheAppPassesOnItsSessionAndWhereGluonsFilesAreAndNothingElse() {
        for key in ["HOME", "PATH", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR", "GLUON_APP_SUPPORT",
                    "GLUON_GPTK_DIR", "GLUON_STEAM_PATH", "GLUON_STEAM_STATUS_FILE"] {
            XCTAssertTrue(ProgramRun.passesOn(key), key)
        }
        for key in ["GLUON_RUNTIME_ROOT", "GLUON_VARIANT", "GLUON_D3D11", "GLUON_NO_QUIRKS", "WINEDEBUG", "WINEPREFIX",
                    "DYLD_INSERT_LIBRARIES", "DYLD_FALLBACK_LIBRARY_PATH", "SteamAppId", "STEAM_COMPAT_DATA_PATH",
                    "FEX_APP_CONFIG_LOCATION"] {
            XCTAssertFalse(ProgramRun.passesOn(key), key)
        }
    }

    func testTheLogIsBesideTheGamesAndOnePerGame() {
        XCTAssertEqual(ProgramRun.logPath(appSupport: "/S", appId: "7"), "/S/last-program-7.log")
        XCTAssertEqual(ProgramRun.logPath(appSupport: "/S", appId: "8"), "/S/last-program-8.log")
    }
}
