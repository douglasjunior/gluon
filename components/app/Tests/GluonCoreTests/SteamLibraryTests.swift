import XCTest
@testable import GluonCore

final class SteamLibraryTests: XCTestCase {
    private var steam: URL!

    override func setUpWithError() throws {
        steam = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-test-" + UUID().uuidString)
        for folder in ["config", "steamapps"] {
            try FileManager.default.createDirectory(at: steam.appendingPathComponent(folder),
                                                    withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: steam) }

    private func writeMapping(_ entries: String) throws {
        try """
        "InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" {
        \(entries)
        } } } } }
        """.write(to: steam.appendingPathComponent("config/config.vdf"), atomically: true, encoding: .utf8)
    }

    private func installGame(_ id: String, _ name: String, lastPlayed: Int, size: Int? = nil,
                             prefix: Bool = false) throws {
        let sizeField = size.map { #" "SizeOnDisk" "\#($0)""# } ?? ""
        try #""AppState" { "appid" "\#(id)" "name" "\#(name)" "LastPlayed" "\#(lastPlayed)"\#(sizeField) }"#
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_\(id).acf"), atomically: true,
                   encoding: .utf8)
        if prefix {
            try FileManager.default.createDirectory(at: steam.appendingPathComponent("steamapps/compatdata/\(id)/pfx"),
                                                    withIntermediateDirectories: true)
        }
    }

    private var games: [GameEntry] { SteamLibrary(steamSupport: steam).games() }

    func testListsTheInstalledGamesMappedToGluon() throws {
        try writeMapping("""
          "0" { "name" "gluon_proton" "priority" "75" }
          "42" { "name" "gluon_proton" }
          "43" { "name" "proton_9" }
          "44" { "name" "gluon_proton" }
        """)
        try installGame("42", "Test Game", lastPlayed: 1_700_000_000, size: 1234)
        XCTAssertEqual(games.count, 1)   // 43 is another tool's, 44 has no manifest
        XCTAssertEqual(games.first?.name, "Test Game")
        XCTAssertEqual(games.first?.sizeOnDisk, 1234)
        XCTAssertEqual(games.first?.isDefault, true)
    }

    func testListsGamesWithAPrefixOnlyWhenGluonIsTheGlobalDefault() throws {
        try installGame("42", "Explicit Gluon", lastPlayed: 1_700_000_000, prefix: true)
        try installGame("43", "Other Tool", lastPlayed: 1_700_000_200, prefix: true)
        try installGame("50", "Default Gluon", lastPlayed: 1_700_000_100, prefix: true)
        try installGame("60", "Default Entry", lastPlayed: 1_700_000_050, prefix: true)
        let perGame = """
          "42" { "name" "gluon_proton" }
          "43" { "name" "proton_9" }
          "60" { "name" "" "config" "" "priority" "250" }
        """

        try writeMapping(#""0" { "name" "gluon_proton" "priority" "75" }"# + "\n" + perGame)
        XCTAssertEqual(games.map(\.id), ["50", "60", "42"])

        try writeMapping(#""0" { "name" "proton_9" "priority" "75" }"# + "\n" + perGame)
        XCTAssertEqual(games.map(\.id), ["42"])
    }

    func testSteamsRedistributablesAreNotAGame() throws {
        try installGame("228980", "Steamworks Common Redistributables", lastPlayed: 0, prefix: true)
        try installGame("50", "Game", lastPlayed: 1, prefix: true)
        try writeMapping(#""0" { "name" "gluon_proton" "priority" "75" }"#)
        XCTAssertEqual(games.map(\.id), ["50"])

        try writeMapping(#""228980" { "name" "gluon_proton" }"#)
        XCTAssertEqual(games, [])
    }

    // MARK: Where a game is installed

    func testTheInstallationIsTheLibraryThatHoldsTheManifestWithItsFolders() throws {
        let second = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-lib-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: second) }
        try FileManager.default.createDirectory(at: second.appendingPathComponent("steamapps"),
                                                withIntermediateDirectories: true)
        try """
        "libraryfolders" { "0" { "path" "\(steam.path)" } "1" { "path" "\(second.path)" } }
        """.write(to: steam.appendingPathComponent("steamapps/libraryfolders.vdf"), atomically: true, encoding: .utf8)
        try #""AppState" { "appid" "271590" "name" "GTA V" "installdir" "Grand Theft Auto V" }"#
            .write(to: second.appendingPathComponent("steamapps/appmanifest_271590.acf"), atomically: true,
                   encoding: .utf8)
        let installation = try XCTUnwrap(SteamLibrary(steamSupport: steam).installation(ofAppID: "271590"))
        XCTAssertEqual(installation.library.path, second.path)
        XCTAssertEqual(installation.installPath.path, second.path + "/steamapps/common/Grand Theft Auto V")
        XCTAssertEqual(installation.compatData.path, second.path + "/steamapps/compatdata/271590")
    }

    func testAGameWithoutAManifestOrAnInstallFolderHasNoInstallation() throws {
        try installGame("42", "No Folder", lastPlayed: 1)
        XCTAssertNil(SteamLibrary(steamSupport: steam).installation(ofAppID: "42"))
        XCTAssertNil(SteamLibrary(steamSupport: steam).installation(ofAppID: "99"))
    }
}
