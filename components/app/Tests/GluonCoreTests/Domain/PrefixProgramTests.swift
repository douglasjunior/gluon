import XCTest
@testable import GluonCore

final class PrefixProgramTests: XCTestCase {
    func testOnlyShortcutsAreListedByTheirNameWithoutTheExtension() {
        XCTAssertEqual(PrefixProgram.title(ofShortcut: "Rockstar Games Launcher.lnk"), "Rockstar Games Launcher")
        XCTAssertEqual(PrefixProgram.title(ofShortcut: "App.LNK"), "App")
        XCTAssertNil(PrefixProgram.title(ofShortcut: "Website.url"))
        XCTAssertNil(PrefixProgram.title(ofShortcut: "readme.txt"))
        XCTAssertNil(PrefixProgram.title(ofShortcut: ".lnk"))
    }

    func testAFilesTitleIsItsNameWithoutTheExtension() {
        XCTAssertEqual(PrefixProgram.title(ofFile: URL(fileURLWithPath: "/p/Social Club.v2.exe")), "Social Club.v2")
    }

    func testUninstallShortcutsAreNotListedInAnyCase() {
        XCTAssertNil(PrefixProgram.title(ofShortcut: "Uninstall Game.lnk"))
        XCTAssertNil(PrefixProgram.title(ofShortcut: "UNINSTALL.lnk"))
        XCTAssertNotNil(PrefixProgram.title(ofShortcut: "Game Uninstall Helper.lnk"))
    }

    private func program(_ title: String, _ folder: String? = nil, from root: String = "/s") -> PrefixProgram {
        PrefixProgram(url: URL(fileURLWithPath: "\(root)/\(title).lnk"), title: title, folder: folder)
    }

    func testOneProgramPerTitleTheFirstFoundWinsAndTheListIsSorted() {
        let startMenu = program("Rockstar Games Launcher", "Rockstar Games")
        let desktop = program("rockstar games launcher", nil, from: "/d")
        let other = program("Alpha")
        let listed = PrefixProgram.listed([startMenu, desktop, other])
        XCTAssertEqual(listed, [other, startMenu])
    }

    func testTheSameTitleInTwoFoldersKeepsTheFirstOnly() {
        XCTAssertEqual(PrefixProgram.listed([program("A", "X"), program("A", "Y")]).map(\.folder), ["X"])
    }
}
