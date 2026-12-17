import XCTest
@testable import GluonKit

final class SteamLibraryTests: XCTestCase {
    private var tmp = ""
    private var library = ""
    private var game = ""

    override func setUp() {
        tmp = makeTemp()
        library = FileSystem.join(tmp, "Library/Application Support/Steam")
        game = FileSystem.join(library, "steamapps/common/My Game – Édition")
        mkdir(game)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    // MARK: Pure: where

    func testTheSteamappsFolderIsTheLastOneFollowedByCommon() {
        XCTAssertEqual(SteamLibrary.steamapps(installPath: "/a/Steam/steamapps/common/Bioshock"), "/a/Steam/steamapps")
        XCTAssertEqual(SteamLibrary.steamapps(installPath: "/Volumes/G/Lib/steamapps/common/X/bin"),
                       "/Volumes/G/Lib/steamapps")
        XCTAssertEqual(SteamLibrary.steamapps(installPath: "/steamapps/common/X"), "/steamapps")
        XCTAssertEqual(SteamLibrary.steamapps(installPath: "/a/steamapps/b/steamapps/common/X"), "/a/steamapps/b/steamapps")
    }

    func testAPathOutsideALibraryHasNoSteamappsFolder() {
        XCTAssertNil(SteamLibrary.steamapps(installPath: "/a/games/Bioshock"))
        XCTAssertNil(SteamLibrary.steamapps(installPath: "/a/steamapps/downloading/X"))
        XCTAssertNil(SteamLibrary.steamapps(installPath: "/a/steamapps2/common/X"))
        XCTAssertNil(SteamLibrary.steamapps(installPath: "steamapps/common/X"))
        XCTAssertNil(SteamLibrary.steamapps(installPath: ""))
    }

    func testThePathIsNormalizedBeforeItIsRead() {
        XCTAssertEqual(SteamLibrary.steamapps(installPath: "/a//Steam/./steamapps/common/X/"), "/a/Steam/steamapps")
        XCTAssertEqual(SteamLibrary.steamapps(installPath: "/a/Steam/steamapps/common/X/../Y"), "/a/Steam/steamapps")
        XCTAssertNil(SteamLibrary.steamapps(installPath: "/a/Steam/steamapps/common/.."))
    }

    // MARK: Checks

    func testTheLibraryIsTheFolderThatHoldsSteamapps() {
        XCTAssertEqual(SteamLibrary.lookup(installPath: game), .found(SteamLibrary(root: library)))
    }

    func testAGameInASubfolderOfItsInstallFolderHasTheSameLibrary() {
        let bin = FileSystem.join(game, "bin")
        mkdir(bin)
        XCTAssertEqual(SteamLibrary.lookup(installPath: bin), .found(SteamLibrary(root: library)))
    }

    func testALibraryReachedThroughASymlinkIsResolved() {
        let alias = FileSystem.join(tmp, "alias")
        link(library, alias)
        XCTAssertEqual(SteamLibrary.lookup(installPath: FileSystem.join(alias, "steamapps/common/My Game – Édition")),
                       .found(SteamLibrary(root: library)))
    }

    func testASteamappsLinkToAFolderWithAnotherNameFailsTheChecks() {
        let other = FileSystem.join(tmp, "Other")
        mkdir(FileSystem.join(other, "games/common/X"))
        link(FileSystem.join(other, "games"), FileSystem.join(other, "steamapps"))
        XCTAssertEqual(SteamLibrary.lookup(installPath: FileSystem.join(other, "steamapps/common/X")),
                       .unusable(root: other))
    }

    func testAMissingSteamappsFolderIsNoLibrary() {
        XCTAssertEqual(SteamLibrary.lookup(installPath: FileSystem.join(tmp, "gone/steamapps/common/X")), .noLibrary)
    }

    func testAPathOutsideALibraryIsNoLibrary() {
        XCTAssertEqual(SteamLibrary.lookup(installPath: FileSystem.join(tmp, "games/X")), .noLibrary)
    }

    func testALibraryWhoseFolderIsNotWritableIsNotUsed() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: library) }
        guard !FileSystem.isWritable(library) else { throw XCTSkip("running as a user that ignores permissions") }
        XCTAssertEqual(SteamLibrary.lookup(installPath: game), .unusable(root: library))
    }

    // MARK: The launch environment

    func testTheEnvironmentNamesTheGameByItsInstallPath() {
        XCTAssertEqual(SteamLibrary.lookup(env: ["STEAM_COMPAT_INSTALL_PATH": game]), .found(SteamLibrary(root: library)))
        XCTAssertEqual(SteamLibrary.lookup(env: ["STEAM_COMPAT_INSTALL_PATH": FileSystem.join(tmp, "games/X")]),
                       .noLibrary)
    }

    func testAnEnvironmentWithoutAnInstallPathNamesNoGame() {
        XCTAssertEqual(SteamLibrary.lookup(env: [:]), .noGame)
        XCTAssertEqual(SteamLibrary.lookup(env: ["STEAM_COMPAT_INSTALL_PATH": ""]), .noGame)
    }
}
