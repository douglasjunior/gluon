import XCTest
@testable import GluonKit
@testable import GluonCore

final class TipsOfferTests: XCTestCase {
    private func state(pending: [String] = [], dismissed: Set<String> = []) -> GameState {
        var state = GameState()
        state.pendingTips = pending
        state.dismissedTips = dismissed
        return state
    }

    func testAPendingTipOfTheGameIsOfferedWithTheGamesName() throws {
        let offer = try XCTUnwrap(TipsOffer.make(appId: "271590", state: state(pending: ["windowed-mode"]),
                                                 steamName: "Grand Theft Auto V Legacy"))
        XCTAssertEqual(offer.gameName, "Grand Theft Auto V Legacy")
        XCTAssertEqual(offer.tips.map(\.id), ["windowed-mode"])
        XCTAssertEqual(GameOffer.tips(offer).key, "tips:271590:windowed-mode")
    }

    func testNothingIsOfferedForNoPendingTipADismissedOneOrOneTheTableNoLongerHas() {
        XCTAssertNil(TipsOffer.make(appId: "271590", state: state(), steamName: "G"))
        XCTAssertNil(TipsOffer.make(appId: "271590", state: state(pending: ["windowed-mode"],
                                                                  dismissed: ["windowed-mode"]), steamName: "G"))
        XCTAssertNil(TipsOffer.make(appId: "271590", state: state(pending: ["removed"]), steamName: "G"))
        XCTAssertNil(TipsOffer.make(appId: "1", state: state(pending: ["windowed-mode"]), steamName: "G"))
    }

    /// A tip is English table data that the app translates by its text, so the translation must exist in the file the
    /// app ships.
    func testEveryTipInTheTableHasAPortugueseTranslation() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/pt-BR.lproj/Localizable.strings")
        let strings = try XCTUnwrap(NSDictionary(contentsOf: file) as? [String: String])
        XCTAssertFalse(GameTips.all.isEmpty)
        for tip in GameTips.all {
            XCTAssertNotNil(strings[tip.text], "no pt-BR translation of the tip \(tip.id): \(tip.text)")
        }
    }
}
