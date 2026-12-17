import XCTest
import GluonKit
@testable import GluonCore

@MainActor
final class GameOfferPresenterTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var store = GameStateStore()
    private var dialogs: [String] = []
    private var activations = 0
    private var appSupport: String { store.paths.appSupport.path }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-offers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        store = GameStateStore(paths: Paths(home: home))
        dialogs = []
        activations = 0
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func presenter() -> GameOfferPresenter {
        GameOfferPresenter(store: store, steamName: { $0 == "7670" ? "BioShock" : nil },
                              show: { self.dialogs.append($0.gameName ?? $0.appId) },
                              activate: { self.activations += 1 })
    }

    private func savePending(_ appId: String) throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.pendingSuggestion = .lowerDirectX(.d3d9)
        state.exe = "/games/\(appId).exe"
        try state.save(appSupport: appSupport, appId: appId)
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

    func testNothingIsShownWithoutAPendingOffer() throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        try state.save(appSupport: appSupport, appId: "7670")
        presenter().presentPending()
        XCTAssertEqual(dialogs, [])
        XCTAssertEqual(activations, 0)
    }

    func testAnAnsweredOfferIsNotShownAgain() throws {
        try savePending("7670")
        let presenter = presenter()
        presenter.presentPending()
        try store.setUseLowerDirectX(true, appId: "7670")
        XCTAssertEqual(store.pendingOffers { _ in nil }, [])
    }

    func testDecliningIsRememberedAcrossRuns() throws {
        try savePending("7670")
        let first = presenter()
        first.presentPending()
        try store.dismiss(.lowerDirectX(.d3d9), appId: "7670")
        let state = GameState.load(appSupport: appSupport, appId: "7670")
        XCTAssertEqual(state.dismissedSuggestions, [.lowerDirectX(.d3d9)])
        XCTAssertNil(state.pendingSuggestion)
        dialogs = []
        presenter().presentPending()
        XCTAssertEqual(dialogs, [])
    }

    func testChoosingTheRuntimeAnswersARuntimeOffer() throws {
        var state = GameState()
        state.directX = [.d3d11]
        state.pendingSuggestion = .variant(.arm64)
        try state.save(appSupport: appSupport, appId: "7670")
        XCTAssertEqual(store.pendingOffers { _ in "BioShock" }.map(\.appId), ["7670"])
        try store.setVariant(.arm64, appId: "7670")
        XCTAssertEqual(store.pendingOffers { _ in nil }, [])
        XCTAssertEqual(GameState.load(appSupport: appSupport, appId: "7670").variant, .arm64)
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

    func testARuntimeOfferIsShownWithTheGameName() throws {
        var state = GameState()
        state.pendingRuntime = RuntimeRequest(variant: .cx, reason: .needsD3D12)
        try state.save(appSupport: appSupport, appId: "7670")
        presenter().presentPending()
        XCTAssertEqual(dialogs, ["BioShock"])
        XCTAssertEqual(activations, 1)
    }

    func testAGameThatHoldsBothKindsOfOfferShowsBoth() throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.pendingSuggestion = .lowerDirectX(.d3d9)
        state.pendingRuntime = RuntimeRequest(variant: .cx, reason: .needsD3D12)
        try state.save(appSupport: appSupport, appId: "7670")
        let presenter = presenter()
        presenter.presentPending()
        presenter.presentPending()
        XCTAssertEqual(dialogs, ["BioShock", "BioShock"])
    }

    func testANewOfferForAGameAlreadyShownIsShownInTheSameRun() throws {
        try savePending("7670")
        let presenter = presenter()
        presenter.presentPending()
        try store.dismiss(.lowerDirectX(.d3d9), appId: "7670")
        var state = GameState.load(appSupport: appSupport, appId: "7670")
        state.pendingSuggestion = .variant(.arm64)
        try state.save(appSupport: appSupport, appId: "7670")
        presenter.presentPending()
        XCTAssertEqual(dialogs, ["BioShock", "BioShock"])
        XCTAssertEqual(activations, 2)
    }
}
