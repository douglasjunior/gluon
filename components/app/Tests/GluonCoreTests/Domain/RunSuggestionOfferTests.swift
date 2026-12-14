import XCTest
import GluonKit
@testable import GluonCore

final class RunSuggestionOfferTests: XCTestCase {
    private func pending(_ suggestion: RunSuggestion? = .lowerDirectX(.d3d9),
                         _ edit: (inout GameState) -> Void = { _ in }) -> GameState {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.exe = "/Steam/steamapps/common/BioShock/Builds/Release/BioShock.exe"
        state.pendingSuggestion = suggestion
        edit(&state)
        return state
    }

    func testAPendingLowerPathBecomesAnOfferFromThePreferredToTheLowerPath() {
        let offer = RunSuggestionOffer.make(appId: "7670", state: pending(), steamName: "BioShock")
        XCTAssertEqual(offer, RunSuggestionOffer(id: "7670", gameName: "BioShock", suggestion: .lowerDirectX(.d3d9)))
    }

    func testAPendingRuntimeBecomesAnOffer() {
        let offer = RunSuggestionOffer.make(appId: "7670", state: pending(.variant(.arm64)), steamName: "BioShock")
        XCTAssertEqual(offer?.suggestion, .variant(.arm64))
    }

    func testNoOfferWithoutAPendingSuggestion() {
        XCTAssertNil(RunSuggestionOffer.make(appId: "1", state: pending(nil), steamName: "G"))
    }

    func testNoOfferForALowerPathThatIsChosenOrNoLongerThere() {
        XCTAssertNil(RunSuggestionOffer.make(appId: "1", state: pending { $0.useLowerDirectX = true }, steamName: "G"))
        XCTAssertNil(RunSuggestionOffer.make(appId: "1", state: pending { $0.directX = [.d3d11] }, steamName: "G"))
        XCTAssertNil(RunSuggestionOffer.make(appId: "1", state: pending { $0.directX = [.d3d9, .d3d10, .d3d11] },
                                             steamName: "G"), "the lower path moved since it was recorded")
    }

    func testNoOfferForARuntimeTheGameAlreadyUses() {
        XCTAssertNil(RunSuggestionOffer.make(appId: "1", state: pending(.variant(.arm64)) { $0.variant = .arm64 },
                                             steamName: "G"))
        XCTAssertNotNil(RunSuggestionOffer.make(appId: "1", state: pending(.variant(.arm64)) { $0.variant = .cx },
                                                steamName: "G"))
    }

    func testNameFallsBackToTheExecutableThenNothing() {
        XCTAssertEqual(RunSuggestionOffer.make(appId: "7670", state: pending(), steamName: nil)?.gameName, "BioShock")
        XCTAssertEqual(RunSuggestionOffer.make(appId: "7670", state: pending(), steamName: "")?.gameName, "BioShock")
        let unnamed = RunSuggestionOffer.make(appId: "7670", state: pending { $0.exe = "" }, steamName: nil)
        XCTAssertNotNil(unnamed, "an offer without a name is still made; the presentation words the fallback")
        XCTAssertNil(unnamed?.gameName)
    }
}
