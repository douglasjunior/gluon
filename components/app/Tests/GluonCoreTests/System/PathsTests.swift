import XCTest
import GluonKit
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
        try fileManager.createDirectory(at: paths.appSupport.appendingPathComponent("gptk"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.installedAnchorsDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.legacyCompatDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.backupsDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: paths.installedAnchorsDir.appendingPathComponent("1794536281.json"))
        try Data("{}".utf8).write(to: paths.steamStatusFile)
        try SetupState().save(paths)
        try GluonSettings().save(paths)

        paths.removeUserData()

        XCTAssertFalse(fileManager.fileExists(atPath: paths.stateFile.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.settingsFile.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.appSupport.appendingPathComponent("gptk").path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.installedAnchorsDir.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.legacyCompatDir.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.steamStatusFile.path))
        XCTAssertTrue(fileManager.fileExists(atPath: paths.backupsDir.path))
    }

    func testLocationsDeriveFromHome() throws {
        let home = try makeHome()
        let paths = Paths(home: home)
        XCTAssertEqual(paths.logsDir, home.appendingPathComponent("Library/Logs/Gluon"))
        XCTAssertEqual(paths.downloads, home.appendingPathComponent("Downloads"))
    }

    func testLegacyCompatDirIsTheOneTheLauncherReads() throws {
        let paths = Paths(home: try makeHome())
        XCTAssertEqual(paths.legacyCompatDir.path, LegacyCompat.sourceDir(appSupport: paths.appSupport.path))
    }

    func testAnchorsDirHonorsEnvOverrideOverRuntime() throws {
        let home = try makeHome()
        let paths = Paths(home: home)
        let runtime = home.appendingPathComponent("runtime")
        XCTAssertEqual(
            paths.shippedAnchorsDir(runtime: runtime, env: [:]).path,
            runtime.appendingPathComponent("share/gluon/anchors").path
        )
        let custom = home.appendingPathComponent("custom-anchors").path
        XCTAssertEqual(
            paths.shippedAnchorsDir(runtime: runtime, env: ["GLUON_ENABLER_ANCHORS_DIR": custom]).path,
            custom
        )
        setenv("GLUON_ENABLER_ANCHORS_DIR", custom, 1)
        defer { unsetenv("GLUON_ENABLER_ANCHORS_DIR") }
        XCTAssertEqual(Paths(home: home).installedAnchorsDir.path, custom)
    }
}
