import XCTest
import GluonKit
@testable import GluonCore

final class DirectXOfferTests: XCTestCase {
    private func pending(_ edit: (inout GameState) -> Void = { _ in }) -> GameState {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.exe = "/Steam/steamapps/common/BioShock/Builds/Release/BioShock.exe"
        state.suggestionPending = true
        edit(&state)
        return state
    }

    func testAPendingSuggestionBecomesAnOfferFromThePreferredToTheLowerPath() {
        let offer = DirectXOffer.make(appId: "7670", state: pending(), steamName: "BioShock")
        XCTAssertEqual(offer, DirectXOffer(id: "7670", gameName: "BioShock", failed: .d3d10, lower: .d3d9))
    }

    func testWithThreePathsTheOfferIsTheNextOneDown() {
        let offer = DirectXOffer.make(appId: "1", state: pending { $0.directX = [.d3d9, .d3d10, .d3d11] }, steamName: "G")
        XCTAssertEqual(offer?.failed, .d3d11)
        XCTAssertEqual(offer?.lower, .d3d10)
    }

    func testNoOfferWhenNothingIsPendingOrTheUserAlreadyAnswered() {
        XCTAssertNil(DirectXOffer.make(appId: "1", state: pending { $0.suggestionPending = false }, steamName: "G"))
        XCTAssertNil(DirectXOffer.make(appId: "1", state: pending { $0.suggestionDismissed = true }, steamName: "G"))
        XCTAssertNil(DirectXOffer.make(appId: "1", state: pending { $0.useLowerDirectX = true }, steamName: "G"))
        XCTAssertNil(DirectXOffer.make(appId: "1", state: pending { $0.directX = [.d3d11] }, steamName: "G"))
    }

    func testNameFallsBackToTheExecutableThenTheAppId() {
        XCTAssertEqual(DirectXOffer.make(appId: "7670", state: pending(), steamName: nil)?.gameName, "BioShock")
        XCTAssertEqual(DirectXOffer.make(appId: "7670", state: pending(), steamName: "")?.gameName, "BioShock")
        XCTAssertEqual(DirectXOffer.make(appId: "7670", state: pending { $0.exe = "" }, steamName: nil)?.gameName,
                       "App 7670")
    }
}
