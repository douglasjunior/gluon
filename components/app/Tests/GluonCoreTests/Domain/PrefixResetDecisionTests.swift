import XCTest
@testable import GluonCore

final class PrefixResetDecisionTests: XCTestCase {
    func testAGameThatNeverRanHasNothingToReset() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: false, serverRunning: false, programOpen: false), .nothingToReset)
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: false, serverRunning: true, programOpen: false), .nothingToReset)
    }

    func testARunningServerRefusesTheReset() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: true, serverRunning: true, programOpen: false), .refuseWhileRunning)
    }

    func testAnIdlePrefixIsConfirmedFirst() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: true, serverRunning: false, programOpen: false), .confirm)
    }

    /// Between a program's start and its Wine server, and while the server ends, only Gluon knows the program is open.
    func testAProgramGluonHasOpenRefusesTheResetWithOrWithoutAServer() {
        XCTAssertEqual(PrefixResetDecision.decide(prefixExists: true, serverRunning: false, programOpen: true),
                       .refuseWhileRunning)
    }
}
