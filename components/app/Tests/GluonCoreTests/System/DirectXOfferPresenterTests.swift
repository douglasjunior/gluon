import XCTest
import GluonKit
@testable import GluonCore

@MainActor
final class DirectXOfferPresenterTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var store = GameStateStore()
    private var notified: [String] = []
    private var windows: [String] = []
    private var canNotify = true

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-offers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        store = GameStateStore(paths: Paths(home: home))
        notified = []
        windows = []
        canNotify = true
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func presenter() -> DirectXOfferPresenter {
        DirectXOfferPresenter(store: store, steamName: { $0 == "7670" ? "BioShock" : nil },
                              notify: { offer in
                                  if self.canNotify { self.notified.append(offer.gameName) }
                                  return self.canNotify
                              },
                              showWindow: { self.windows.append($0.gameName) })
    }

    private func savePending(_ appId: String) throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.suggestionPending = true
        state.exe = "/games/\(appId).exe"
        try store.save(state, appId: appId)
    }

    func testAPendingOfferIsNotifiedOnceNoMatterHowOftenTheAppActivates() async throws {
        try savePending("7670")
        let presenter = presenter()
        await presenter.presentPending()
        await presenter.presentPending()
        XCTAssertEqual(notified, ["BioShock"])
        XCTAssertEqual(windows, [])
    }

    func testDeniedNotificationsFallBackToTheWindow() async throws {
        canNotify = false
        try savePending("7670")
        await presenter().presentPending()
        XCTAssertEqual(windows, ["BioShock"])
    }

    func testNothingIsShownWithoutAPendingOffer() async throws {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        try store.save(state, appId: "7670")
        await presenter().presentPending()
        XCTAssertEqual(notified, [])
        XCTAssertEqual(windows, [])
    }

    func testAcceptingSwitchesTheGameAndItIsNotShownAgain() async throws {
        try savePending("7670")
        let presenter = presenter()
        await presenter.presentPending()
        let offer = try XCTUnwrap(store.pendingOffers { _ in "BioShock" }.first)
        try presenter.accept(offer)
        XCTAssertTrue(store.load(appId: "7670").useLowerDirectX)
        XCTAssertEqual(store.pendingOffers { _ in nil }, [])
    }

    func testDecliningIsRememberedAcrossRuns() async throws {
        try savePending("7670")
        let first = presenter()
        await first.presentPending()
        try first.decline(try XCTUnwrap(store.pendingOffers { _ in nil }.first))
        // The launcher cannot offer it again (suggestionDismissed), and a new run of the app finds nothing.
        XCTAssertTrue(store.load(appId: "7670").suggestionDismissed)
        notified = []
        await presenter().presentPending()
        XCTAssertEqual(notified, [])
    }

    func testAnUnansweredOfferIsShownAgainWhenTheAppRunsAgain() async throws {
        try savePending("7670")
        await presenter().presentPending()
        await presenter().presentPending()
        XCTAssertEqual(notified, ["BioShock", "BioShock"])
    }

    func testEveryPendingGameIsShown() async throws {
        try savePending("7670")
        try savePending("12")
        await presenter().presentPending()
        XCTAssertEqual(notified, ["12", "BioShock"])
    }
}
