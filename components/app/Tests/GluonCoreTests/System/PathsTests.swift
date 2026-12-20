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
        try fileManager.createDirectory(at: paths.toolDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.runtimeDir(.cx), withIntermediateDirectories: true)
        let toolWork = paths.newToolWorkDir()
        try fileManager.createDirectory(at: toolWork, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.newRuntimeWorkDir(.arm64), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.catalogDir, withIntermediateDirectories: true)

        paths.removeUserData()

        XCTAssertFalse(fileManager.fileExists(atPath: toolWork.path), "a stopped tool install's folder goes too")

        XCTAssertFalse(fileManager.fileExists(atPath: paths.toolDir.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.runtimesDir.path))
        XCTAssertFalse(fileManager.fileExists(atPath: paths.catalogDir.path))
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

    func testToolAndRuntimesFollowTheLayoutTheLauncherReads() throws {
        let paths = Paths(home: try makeHome())
        let layout = GluonLayout(appSupport: paths.appSupport.path)
        XCTAssertEqual(paths.toolDir.path, layout.toolDir)
        XCTAssertEqual(paths.runtimesDir.path, layout.runtimesDir)
        XCTAssertEqual(paths.runtimeDir(.arm64).path, layout.runtimeDir(.arm64))
    }

    func testAnchorsDirIsTheInstalledToolsUnlessOverridden() throws {
        let home = try makeHome()
        let paths = Paths(home: home)
        XCTAssertEqual(paths.shippedAnchorsDir(env: [:]), paths.toolDir.appendingPathComponent("share/gluon/anchors"))
        let custom = home.appendingPathComponent("custom-anchors").path
        XCTAssertEqual(paths.shippedAnchorsDir(env: ["GLUON_ENABLER_ANCHORS_DIR": custom]).path, custom)
        setenv("GLUON_ENABLER_ANCHORS_DIR", custom, 1)
        defer { unsetenv("GLUON_ENABLER_ANCHORS_DIR") }
        XCTAssertEqual(Paths(home: home).installedAnchorsDir.path, custom)
    }

    func testBundledToolComesFromTheBundleOrTheOverride() throws {
        let resources = try makeHome()
        let bundleDir = resources.appendingPathComponent("Fake.bundle")
        try FileManager.default.createDirectory(at: bundleDir.appendingPathComponent("Contents/Resources/tool"),
                                                withIntermediateDirectories: true)
        let bundle = try XCTUnwrap(Bundle(url: bundleDir))
        let tool = try XCTUnwrap(Paths.bundledTool(bundle: bundle, env: [:]))
        XCTAssertEqual(tool.lastPathComponent, "tool")
        XCTAssertEqual(Paths.bundledTool(bundle: bundle, env: ["GLUON_APP_TOOL": "/dev/tool"])?.path, "/dev/tool")
    }

    func testTheSteamClientFolderIsInsideSteamSupport() throws {
        let paths = Paths(home: try makeHome())
        XCTAssertEqual(paths.steamClientDir.path,
                       paths.steamSupport.path + "/Steam.AppBundle/Steam/Contents/MacOS")
    }
}
