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

    func testSymlinkedPublicAndDefaultProfilesAreNotRead() throws {
        try touch("users/Public/Desktop/Public Thing.lnk")
        try touch("users/Default/Desktop/Default Thing.lnk")
        try touch("users/douglas/Desktop/Mine.lnk")
        try FileManager.default.createSymbolicLink(at: driveC.appendingPathComponent("users/steamuser"),
                                                   withDestinationURL: driveC.appendingPathComponent("users/douglas"))
        XCTAssertEqual(found.map(\.title), ["Mine"])
    }
}
