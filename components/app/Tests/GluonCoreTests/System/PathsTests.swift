import XCTest
@testable import GluonCore

final class PathsTests: XCTestCase {
    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-paths-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    func testRemoveUserDataKeepsTheSteamBackups() throws {
        let fileManager = FileManager.default
        let paths = Paths(home: try makeHome())
        try fileManager.createDirectory(at: paths.gptkDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.anchorsDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.backupsDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: paths.anchorsDir.appendingPathComponent("1794536281.json"))
        try Data("{}".utf8).write(to: paths.steamStatusFile)
        try SetupState().save(paths)
        try AppSettings().save(paths)

        paths.removeUserData()

        XCTAssertFalse(fileManager.fileExists(atPath: paths.stateFile.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.settingsFile.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.appSupport.appendingPathComponent("gptk").path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.anchorsDir.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.steamStatusFile.path))
        XCTAssertTrue(fileManager.fileExists(atPath: paths.backupsDir.path))
    }

    func testLocationsDeriveFromHome() throws {
        let home = try makeHome()
        let paths = Paths(home: home)
        XCTAssertEqual(paths.logsDir, home.appendingPathComponent("Library/Logs/Gluon"))
        XCTAssertEqual(paths.downloads, home.appendingPathComponent("Downloads"))
        XCTAssertEqual(
            paths.legacySignaturesDir,
            home.appendingPathComponent("Library/Application Support/notproton/signatures/macos.arm64")
        )
    }

    func testAnchorsDirHonorsEnvOverride() throws {
        let home = try makeHome()
        let custom = home.appendingPathComponent("custom-anchors").path
        setenv("GLUON_ENABLER_ANCHORS_DIR", custom, 1)
        defer { unsetenv("GLUON_ENABLER_ANCHORS_DIR") }
        XCTAssertEqual(Paths(home: home).anchorsDir.path, custom)
    }
}
