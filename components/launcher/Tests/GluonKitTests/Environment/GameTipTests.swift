import XCTest
@testable import GluonKit

final class GameTipTests: XCTestCase {
    func testGtaHasItsTwoTipsInOrder() {
        XCTAssertEqual(GameTips.tips(for: "271590").map(\.id), ["windowed-mode", "rockstar-cloud-saves"])
        XCTAssertEqual(GameTips.tips(for: "1"), [])
    }

    func testOnlyTheTipsNotDismissedArePending() {
        let tips = [GameTip(id: "a", text: "A"), GameTip(id: "b", text: "B")]
        XCTAssertEqual(GameTips.undismissedIds(tips, dismissed: []), ["a", "b"])
        XCTAssertEqual(GameTips.undismissedIds(tips, dismissed: ["a"]), ["b"])
        XCTAssertEqual(GameTips.undismissedIds(tips, dismissed: ["a", "b", "gone"]), [])
    }
}
