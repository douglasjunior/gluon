import XCTest
import GluonKit
@testable import GluonCore

final class VariantChangeDecisionTests: XCTestCase {
    private func decide(_ requested: WineVariant?, current: WineVariant? = nil, target: WineVariant? = nil,
                        effective: WineVariant = .cx, allowed: Bool = true) -> VariantChangeDecision {
        VariantChangeDecision.decide(requested: requested, current: current, target: target ?? requested ?? .cx,
                                     effective: effective, allowed: allowed)
    }

    func testAChangeThatMovesTheGameToAnotherRuntimeIsConfirmed() {
        XCTAssertEqual(decide(.arm64), .confirm)
        XCTAssertEqual(decide(nil, current: .cx, target: .arm64), .confirm, "back to a default that runs elsewhere")
    }

    func testAChangeThatKeepsTheGameWhereItRunsIsSavedAtOnce() {
        XCTAssertEqual(decide(.cx), .apply, "pinning the runtime it already runs on")
        XCTAssertEqual(decide(nil, current: .cx, target: .cx), .apply)
    }

    func testTheSavedChoiceOrARuntimeThatCannotRunTheGameDoesNothing() {
        XCTAssertEqual(decide(.arm64, current: .arm64, effective: .arm64), .ignore)
        XCTAssertEqual(decide(nil, current: nil), .ignore)
        XCTAssertEqual(decide(.arm64, allowed: false), .ignore)
    }
}
