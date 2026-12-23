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

    private var appSupport: String { store.paths.appSupport.path }

    private func game(pending: Bool = false) -> GameState {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.pendingSuggestion = pending ? .lowerDirectX(.d3d9) : nil
        return state
    }

    private func save(_ state: GameState, appId: String) throws { try state.save(appSupport: appSupport, appId: appId) }

    private func load(_ appId: String) -> GameState { GameState.load(appSupport: appSupport, appId: appId) }

    private var gamesDir: URL { URL(fileURLWithPath: GameState.directory(appSupport: appSupport)) }

    func testTheGamesFolderIsGameStatesAndIsRemovedWithTheUserData() throws {
        try save(game(), appId: "7670")
        XCTAssertEqual(gamesDir.lastPathComponent, GameState.folderName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: gamesDir.appendingPathComponent("7670.json").path))
        store.paths.removeUserData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: gamesDir.path))
    }

    func testAllListsOnlyAppIdFiles() throws {
        try save(game(), appId: "7670")
        try save(game(), appId: "292030")
        try Data("{}".utf8).write(to: gamesDir.appendingPathComponent("notes.json"))
        try Data("{}".utf8).write(to: gamesDir.appendingPathComponent("5.json.tmp"))
        XCTAssertEqual(Set(store.all().keys), ["7670", "292030"])
    }

    func testChoosingTheLowerPathEndsThePendingOfferAndKeepsTheRest() throws {
        try save(game(pending: true), appId: "7670")
        try store.setUseLowerDirectX(true, appId: "7670")
        let state = load("7670")
        XCTAssertTrue(state.useLowerDirectX)
        XCTAssertNil(state.pendingSuggestion)
        XCTAssertEqual(state.directX, [.d3d9, .d3d10])
        try store.setUseLowerDirectX(false, appId: "7670")
        XCTAssertFalse(load("7670").useLowerDirectX)
        XCTAssertEqual(load("7670").dismissedSuggestions, [])
    }

    func testDismissingWithdrawsTheOfferForGood() throws {
        try save(game(pending: true), appId: "7670")
        try store.dismiss(.lowerDirectX(.d3d9), appId: "7670")
        let state = load("7670")
        XCTAssertNil(state.pendingSuggestion)
        XCTAssertEqual(state.dismissedSuggestions, [.lowerDirectX(.d3d9)])
        XCTAssertFalse(state.useLowerDirectX)
    }

    func testAnAnswerKeepsTheFieldsAlreadyOnDisk() throws {
        try save(game(), appId: "7670")
        // The launcher detected a new generation after the app last read the file.
        var launcher = load("7670")
        launcher.directX = [.d3d9, .d3d10, .d3d11]
        try save(launcher, appId: "7670")
        try store.setUseLowerDirectX(true, appId: "7670")
        XCTAssertEqual(load("7670").directX, [.d3d9, .d3d10, .d3d11])
    }

    func testPendingOffersAreSortedAndUseSteamNames() throws {
        try save(game(pending: true), appId: "7670")
        try save(game(pending: true), appId: "100")
        try save(game(pending: false), appId: "5")
        let offers = store.pendingOffers { $0 == "7670" ? "BioShock" : nil }
        XCTAssertEqual(offers.map(\.appId), ["100", "7670"])
        XCTAssertEqual(offers.last?.gameName, "BioShock")
    }

    func testTheRuntimeChoiceKeepsTheOtherFields() throws {
        try save(game(pending: true), appId: "7670")
        try store.setVariant(.arm64, appId: "7670")
        XCTAssertEqual(load("7670").variant, .arm64)
        XCTAssertEqual(load("7670").directX, [.d3d9, .d3d10])
        XCTAssertEqual(load("7670").pendingSuggestion, .lowerDirectX(.d3d9), "a suggestion of another remedy waits")
        try store.setVariant(nil, appId: "7670")
        XCTAssertNil(load("7670").variant)
        // A game that never ran gets its file from the choice.
        try store.setVariant(.cx, appId: "42")
        XCTAssertEqual(load("42").variant, .cx)
    }

    func testClearingAPendingRuntimeClearsOnlyThatRuntime() throws {
        var waitsForArm = game()
        waitsForArm.pendingRuntime = RuntimeRequest(variant: .arm64, reason: .variantChosen)
        var waitsForCx = game()
        waitsForCx.pendingRuntime = RuntimeRequest(variant: .cx, reason: .needsD3D12)
        try save(waitsForArm, appId: "1")
        try save(waitsForArm, appId: "2")
        try save(waitsForCx, appId: "3")
        try store.clearPendingRuntime(.arm64)
        XCTAssertNil(load("1").pendingRuntime)
        XCTAssertNil(load("2").pendingRuntime)
        XCTAssertEqual(load("3").pendingRuntime?.variant, .cx)
        XCTAssertEqual(load("1").directX, [.d3d9, .d3d10])
    }

    func testNotNowToARuntimeOfferClearsThatGameAndChangesNothingElse() throws {
        var waiting = game(pending: true)
        waiting.pendingRuntime = RuntimeRequest(variant: .cx, reason: .needsD3D12)
        waiting.lastStart = GameStart(requirement: .direct3D12, usesD3DMetal: true)
        waiting.variant = .arm64
        try save(waiting, appId: "1")
        try save(waiting, appId: "2")
        try store.clearPendingRuntime(appId: "1")
        var expected = waiting
        expected.pendingRuntime = nil
        XCTAssertEqual(load("1"), expected, "the need persists, so the next launch asks again")
        XCTAssertNotNil(load("2").pendingRuntime)
        XCTAssertEqual(store.pendingOffers { _ in "G" }.map(\.appId), ["1", "2", "2"])
        try store.clearPendingRuntime(appId: "9")
        XCTAssertFalse(FileManager.default.fileExists(atPath: gamesDir.appendingPathComponent("9.json").path))
    }

    func testPendingTipsAreAnOfferUntilTheUserDismissesThemAndOnlyThatClearsThem() throws {
        var state = GameState()
        state.pendingTips = ["windowed-mode"]
        try save(state, appId: "271590")
        let offers = store.pendingOffers(steamName: { _ in "Grand Theft Auto V Legacy" })
        XCTAssertEqual(offers.map(\.key), ["tips:271590:windowed-mode"])
        try store.dismissTips(["windowed-mode"], appId: "271590")
        XCTAssertEqual(load("271590").pendingTips, [])
        XCTAssertEqual(load("271590").dismissedTips, ["windowed-mode"])
        XCTAssertEqual(store.pendingOffers(steamName: { _ in nil }), [])
    }
}
