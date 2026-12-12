import XCTest
import GluonKit
@testable import GluonCore

final class GameStateStoreTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var store = GameStateStore()

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-games-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        store = GameStateStore(paths: Paths(home: home))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func game(pending: Bool = false) -> GameState {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.suggestionPending = pending
        return state
    }

    func testSaveAndLoadRoundTripInTheGamesFolder() throws {
        try store.save(game(pending: true), appId: "7670")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.paths.gamesDir.appendingPathComponent("7670.json").path))
        XCTAssertEqual(store.load(appId: "7670"), game(pending: true))
        XCTAssertEqual(store.load(appId: "99"), GameState())
    }

    func testTheGamesFolderIsGluonKitsAndIsRemovedWithTheUserData() throws {
        try store.save(game(), appId: "7670")
        XCTAssertEqual(store.paths.gamesDir.lastPathComponent, GameState.folderName)
        store.paths.removeUserData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.gamesDir.path))
    }

    func testAllListsOnlyAppIdFiles() throws {
        try store.save(game(), appId: "7670")
        try store.save(game(), appId: "292030")
        try Data("{}".utf8).write(to: store.paths.gamesDir.appendingPathComponent("notes.json"))
        try Data("{}".utf8).write(to: store.paths.gamesDir.appendingPathComponent("5.json.tmp"))
        XCTAssertEqual(Set(store.all().keys), ["7670", "292030"])
    }

    func testChoosingTheLowerPathEndsThePendingOfferAndKeepsTheRest() throws {
        try store.save(game(pending: true), appId: "7670")
        try store.setUseLowerDirectX(true, appId: "7670")
        let state = store.load(appId: "7670")
        XCTAssertTrue(state.useLowerDirectX)
        XCTAssertFalse(state.suggestionPending)
        XCTAssertEqual(state.directX, [.d3d9, .d3d10])
        try store.setUseLowerDirectX(false, appId: "7670")
        XCTAssertFalse(store.load(appId: "7670").useLowerDirectX)
        XCTAssertFalse(store.load(appId: "7670").suggestionDismissed)
    }

    func testDismissingWithdrawsTheOfferForGood() throws {
        try store.save(game(pending: true), appId: "7670")
        try store.dismissOffer(appId: "7670")
        let state = store.load(appId: "7670")
        XCTAssertFalse(state.suggestionPending)
        XCTAssertTrue(state.suggestionDismissed)
        XCTAssertFalse(state.useLowerDirectX)
    }

    func testAChangeReloadsTheFileSoTheLaunchersFieldsSurvive() throws {
        try store.save(game(), appId: "7670")
        // The launcher detects a new generation between the app's read and write of its own state.
        var launcher = store.load(appId: "7670")
        launcher.directX = [.d3d9, .d3d10, .d3d11]
        try store.save(launcher, appId: "7670")
        try store.setUseLowerDirectX(true, appId: "7670")
        XCTAssertEqual(store.load(appId: "7670").directX, [.d3d9, .d3d10, .d3d11])
    }

    func testPendingOffersAreSortedAndUseSteamNames() throws {
        try store.save(game(pending: true), appId: "7670")
        try store.save(game(pending: true), appId: "100")
        try store.save(game(pending: false), appId: "5")
        let offers = store.pendingOffers { $0 == "7670" ? "BioShock" : nil }
        XCTAssertEqual(offers.map(\.id), ["100", "7670"])
        XCTAssertEqual(offers.last?.gameName, "BioShock")
    }

    func testNonNumericAppIdsAreNeverWritten() throws {
        try store.save(game(), appId: "../x")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.gamesDir.path))
    }
}
