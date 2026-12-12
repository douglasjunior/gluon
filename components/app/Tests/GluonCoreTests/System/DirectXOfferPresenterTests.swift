import XCTest
import GluonKit
@testable import GluonCore

@MainActor
final class DirectXOfferPresenterTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var store = GameStateStore()
    private var dialogs: [String] = []
    private var activations = 0

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-offers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        store = GameStateStore(paths: Paths(home: home))
        dialogs = []
        activations = 0
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func presenter() -> DirectXOfferPresenter {
        DirectXOfferPresenter(store: store, steamName: { $0 == "7670" ? "BioShock" : nil },
                              show: { self.dialogs.append($0.gameName) },
                              activate: { self.activations += 1 })
    }

    private func savePending(_ appId: String) throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.suggestionPending = true
        state.exe = "/games/\(appId).exe"
        try store.save(state, appId: appId)
    }

    func testAPendingOfferIsAlwaysPresentedAsADialogOncePerRun() throws {
        try savePending("7670")
        let presenter = presenter()
        presenter.presentPending()
        presenter.presentPending()
        XCTAssertEqual(dialogs, ["BioShock"])
    }

    func testPresentingAnOfferBringsTheAppToTheFrontOnce() throws {
        try savePending("7670")
        try savePending("12")
        let presenter = presenter()
        presenter.presentPending()
        presenter.presentPending()
        XCTAssertEqual(activations, 1)
    }

    func testTheDialogTellsWhereToUndoTheChoice() {
        let offer = DirectXOffer(id: "7670", gameName: "BioShock", failed: .d3d10, lower: .d3d9)
        XCTAssertEqual(DirectXOffer.switchTitle(lower: .d3d9), "Use DirectX 9 for this game")
        XCTAssertTrue(offer.undoHint.contains("Home"))
        XCTAssertTrue(offer.undoHint.contains(DirectXOffer.switchTitle(lower: .d3d9)))
    }

    func testNothingIsShownWithoutAPendingOffer() throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        try store.save(state, appId: "7670")
        presenter().presentPending()
        XCTAssertEqual(dialogs, [])
        XCTAssertEqual(activations, 0)
    }

    func testAcceptingSwitchesTheGameAndItIsNotShownAgain() throws {
        try savePending("7670")
        let presenter = presenter()
        presenter.presentPending()
        try presenter.accept(appId: "7670")
        XCTAssertTrue(store.load(appId: "7670").useLowerDirectX)
        XCTAssertEqual(store.pendingOffers { _ in nil }, [])
    }

    func testDecliningIsRememberedAcrossRuns() throws {
        try savePending("7670")
        let first = presenter()
        first.presentPending()
        try first.decline(appId: "7670")
        // The launcher cannot offer it again (suggestionDismissed), and a new run of the app finds nothing.
        XCTAssertTrue(store.load(appId: "7670").suggestionDismissed)
        dialogs = []
        presenter().presentPending()
        XCTAssertEqual(dialogs, [])
    }

    func testAnUnansweredOfferIsShownAgainWhenTheAppRunsAgain() throws {
        try savePending("7670")
        presenter().presentPending()
        presenter().presentPending()
        XCTAssertEqual(dialogs, ["BioShock", "BioShock"])
    }

    func testEveryPendingGameIsShown() throws {
        try savePending("7670")
        try savePending("12")
        presenter().presentPending()
        XCTAssertEqual(dialogs, ["12", "BioShock"])
    }
}
