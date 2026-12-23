import XCTest
@testable import GluonCore

final class SteamClientVersionTests: XCTestCase {
    func testTakesTheLastStart() {
        let log = """
        [2026-12-16 22:41:02] Client version: 1794536281
        [2026-12-16 22:41:03] something else
        [2026-12-23 09:30:19] Client version: 1797911173
        [2026-12-23 09:30:20] AppID 400 state changed
        """
        XCTAssertEqual(SteamClientVersion.parse(Data(log.utf8)), "1797911173")
    }

    func testNoVersionInTheLog() {
        XCTAssertNil(SteamClientVersion.parse(Data("[2026-12-23 09:30:20] AppID 400 state changed".utf8)))
        XCTAssertNil(SteamClientVersion.parse(Data("Client version: ".utf8)))
    }

    func testNoLog() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(SteamClientVersion.lastStarted(paths: Paths(home: home)))
    }
}
