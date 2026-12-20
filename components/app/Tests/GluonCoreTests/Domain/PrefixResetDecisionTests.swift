import XCTest
@testable import GluonCore

final class PrefixResetDecisionTests: XCTestCase {
    func testAGameThatNeverRanHasNothingToReset() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: false, serverRunning: false), .nothingToReset)
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: false, serverRunning: true), .nothingToReset)
    }

    func testARunningServerRefusesTheReset() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: true, serverRunning: true), .refuseWhileRunning)
    }

    func testAnIdlePrefixIsConfirmedFirst() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: true, serverRunning: false), .confirm)
    }
}
