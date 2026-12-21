import XCTest
@testable import GluonKit

final class GameTipTests: XCTestCase {
    func testGtaHasTheWindowedModeTip() {
        XCTAssertEqual(GameTips.tips(for: "271590").map(\.id), ["windowed-mode"])
        XCTAssertEqual(GameTips.tips(for: "1"), [])
    }

    func testOnlyTheTipsNotDismissedArePending() {
        let tips = [GameTip(id: "a", text: "A"), GameTip(id: "b", text: "B")]
        XCTAssertEqual(GameTips.undismissed(tips, dismissed: []), ["a", "b"])
        XCTAssertEqual(GameTips.undismissed(tips, dismissed: ["a"]), ["b"])
        XCTAssertEqual(GameTips.undismissed(tips, dismissed: ["a", "b", "gone"]), [])
    }
}
