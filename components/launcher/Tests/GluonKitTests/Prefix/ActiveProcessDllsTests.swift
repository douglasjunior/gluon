import XCTest
@testable import GluonKit

final class ActiveProcessDllsTests: XCTestCase {
    func testWithoutValvesFilesLsteamclientIsNamedDirectlyForBothBitnesses() {
        XCTAssertEqual(ActiveProcessDlls.choose(valveFilesInPrefix: []),
                       ActiveProcessDlls(dll32: #"C:\windows\syswow64\lsteamclient.dll"#,
                                         dll64: #"C:\windows\system32\lsteamclient.dll"#))
    }

    func testValvesFilesInThePrefixSteamFolderAreNamedWhenPlaced() {
        let chosen = ActiveProcessDlls.choose(valveFilesInPrefix: ["steamclient.dll", "steamclient64.dll"])
        XCTAssertEqual(chosen.dll32, PrefixSetup.steamFolder + #"\steamclient.dll"#)
        XCTAssertEqual(chosen.dll64, PrefixSetup.steamFolder + #"\steamclient64.dll"#)
    }

    func testEachBitnessFallsBackOnItsOwn() {
        let only64 = ActiveProcessDlls.choose(valveFilesInPrefix: ["steamclient64.dll"])
        XCTAssertEqual(only64.dll32, ActiveProcessDlls.lsteamclient.dll32)
        XCTAssertEqual(only64.dll64, PrefixSetup.steamFolder + #"\steamclient64.dll"#)
        let only32 = ActiveProcessDlls.choose(valveFilesInPrefix: ["steamclient.dll"])
        XCTAssertEqual(only32.dll32, PrefixSetup.steamFolder + #"\steamclient.dll"#)
        XCTAssertEqual(only32.dll64, ActiveProcessDlls.lsteamclient.dll64)
    }

    func testTheBridgeGetsBothPathsInItsEnvironment() {
        let chosen = ActiveProcessDlls(dll32: "32", dll64: "64")
        XCTAssertEqual(chosen.environment, ["GLUON_STEAM_CLIENT_DLL": "32", "GLUON_STEAM_CLIENT_DLL64": "64"])
    }
}
