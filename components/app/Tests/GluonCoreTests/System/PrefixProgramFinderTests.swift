import XCTest
@testable import GluonCore

final class PrefixProgramFinderTests: XCTestCase {
    private var prefix: URL!
    private var driveC: URL { prefix.appendingPathComponent("drive_c") }

    override func setUpWithError() throws {
        prefix = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-prefix-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: driveC, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: prefix) }

    private func touch(_ relative: String) throws {
        let file = driveC.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
    }

    private let userMenu = "users/douglas/AppData/Roaming/Microsoft/Windows/Start Menu"
    private let allUsersMenu = "ProgramData/Microsoft/Windows/Start Menu"

    private var found: [PrefixProgram] { PrefixProgramFinder(prefix: prefix).programs() }

    func testAPrefixWithNoShortcutsListsNothing() {
        XCTAssertEqual(found, [])
    }

    func testTheStartMenuNamesTheProgramAndItsFolder() throws {
        try touch("\(userMenu)/Programs/Rockstar Games/Rockstar Games Launcher.lnk")
        try touch("\(allUsersMenu)/Programs/Tool.lnk")
        XCTAssertEqual(found.map(\.title), ["Rockstar Games Launcher", "Tool"])
        XCTAssertEqual(found.map(\.folder), ["Rockstar Games", nil])
        XCTAssertEqual(found.first?.url.lastPathComponent, "Rockstar Games Launcher.lnk")
    }

    func testTheDesktopRepeatsAStartMenuShortcutOnceAndAddsOthers() throws {
        try touch("\(userMenu)/Programs/Rockstar Games/Rockstar Games Launcher.lnk")
        try touch("users/douglas/Desktop/Rockstar Games Launcher.lnk")
        try touch("users/douglas/Desktop/Only On Desktop.lnk")
        XCTAssertEqual(found.map(\.title), ["Only On Desktop", "Rockstar Games Launcher"])
        XCTAssertEqual(found.last?.folder, "Rockstar Games", "the Start menu copy is the one kept")
    }

    func testUrlFilesUninstallersAndOtherFilesAreLeftOut() throws {
        try touch("\(userMenu)/Programs/Web.url")
        try touch("\(userMenu)/Programs/Uninstall Game.lnk")
        try touch("\(userMenu)/Programs/notes.txt")
        try touch("\(userMenu)/Programs/Game.lnk")
        XCTAssertEqual(found.map(\.title), ["Game"])
    }

    /// Each runtime names the profile folder its own way, so a switch of the game's prefix moves every program of the
    /// user's: a choice from the menu is found where it is now, not where the last scan saw it.
    func testAListedProgramIsFoundInThePrefixActiveWhenItIsOpened() throws {
        try touch("users/crossover/Desktop/Launcher.lnk")
        let listed = try XCTUnwrap(found.first)
        try FileManager.default.moveItem(at: driveC.appendingPathComponent("users/crossover"),
                                         to: driveC.appendingPathComponent("users/douglas"))
        let file = PrefixProgramFinder(prefix: prefix).file(of: .listed(listed))
        XCTAssertEqual(file?.resolvingSymlinksInPath().path,
                       driveC.appendingPathComponent("users/douglas/Desktop/Launcher.lnk").resolvingSymlinksInPath().path)
    }

    func testAProgramTheActivePrefixDoesNotHaveHasNoFile() throws {
        try touch("users/douglas/Desktop/Launcher.lnk")
        try touch("Game/tool.exe")
        let listed = try XCTUnwrap(found.first)
        let picked = driveC.appendingPathComponent("Game/tool.exe")
        let finder = PrefixProgramFinder(prefix: prefix)
        XCTAssertEqual(finder.file(of: .picked(picked)), picked)
        try FileManager.default.removeItem(at: listed.url)
        try FileManager.default.removeItem(at: picked)
        XCTAssertNil(finder.file(of: .listed(listed)))
        XCTAssertNil(finder.file(of: .picked(picked)))
    }

    func testSymlinkedPublicAndDefaultProfilesAreNotRead() throws {
        try touch("users/Public/Desktop/Public Thing.lnk")
        try touch("users/Default/Desktop/Default Thing.lnk")
        try touch("users/douglas/Desktop/Mine.lnk")
        try FileManager.default.createSymbolicLink(at: driveC.appendingPathComponent("users/steamuser"),
                                                   withDestinationURL: driveC.appendingPathComponent("users/douglas"))
        XCTAssertEqual(found.map(\.title), ["Mine"])
    }
}
