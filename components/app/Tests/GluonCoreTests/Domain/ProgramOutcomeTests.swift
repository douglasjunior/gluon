import XCTest
import GluonKit
@testable import GluonCore

final class ProgramOutcomeTests: XCTestCase {
    private func failure(_ outcome: ProgramOutcome) -> ProgramFailure? { ProgramFailure.of(outcome, title: "Launcher") }

    func testALauncherThatCannotRunIsAFailureWithItsReason() {
        XCTAssertEqual(failure(.couldNotStart("no tool")), ProgramFailure(programTitle: "Launcher", detail: "no tool"))
    }

    func testTheLaunchersFailureStatusIsAFailureWithTheLastLines() {
        let tail = (1...7).map { "line \($0)" }
        XCTAssertEqual(failure(.exited(status: ProgramRun.failureStatus, tail: tail))?.detail,
                       "line 3\nline 4\nline 5\nline 6\nline 7")
    }

    func testAnyOtherStatusIsNoFailureOfTheStart() {
        for status: Int32 in [0, 1, 2, 9, 127] {
            XCTAssertNil(failure(.exited(status: status, tail: ["x"])), "\(status)")
        }
    }
}
