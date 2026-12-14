import XCTest
import GluonKit
@testable import GluonCore

final class PendingRuntimeTests: XCTestCase {
    private func waiting(_ variant: WineVariant, _ reason: RuntimeRequest.Reason) -> GameState {
        var state = GameState()
        state.pendingRuntime = RuntimeRequest(variant: variant, reason: reason)
        return state
    }

    func testOneCardPerChosenRuntimeWithItsGamesInOrder() {
        let states = ["30": waiting(.arm64, .variantChosen), "4": waiting(.cx, .variantChosen),
                      "12": waiting(.arm64, .variantChosen), "7": GameState()]
        XCTAssertEqual(PendingRuntime.cards(for: states),
                       [PendingRuntime(variant: .cx, appIds: ["4"]), PendingRuntime(variant: .arm64, appIds: ["12", "30"])])
    }

    func testARuntimeAGameRequiresIsAnOfferNotACard() {
        let states = ["1": waiting(.cx, .needsD3D12), "2": waiting(.cx, .needsD3DMetal)]
        XCTAssertEqual(PendingRuntime.cards(for: states), [])
    }
}
