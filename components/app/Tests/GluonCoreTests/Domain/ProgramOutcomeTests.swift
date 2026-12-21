import XCTest
import GluonKit
@testable import GluonCore

final class ProgramOutcomeTests: XCTestCase {
    private func failure(_ outcome: ProgramOutcome) -> ProgramFailure? { ProgramFailure.of(outcome, appId: "7", title: "Launcher") }

    func testALauncherThatCannotRunIsAFailureWithItsReason() {
        XCTAssertEqual(failure(.couldNotStart("no tool")), ProgramFailure(appId: "7", programTitle: "Launcher", detail: "no tool"))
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

    func testTheLogSaysHowAProgramEndedInWords() {
        XCTAssertEqual(ProgramOutcome.exited(status: 0, tail: ["x"]).logDescription, "ended with status 0")
        XCTAssertEqual(ProgramOutcome.couldNotStart("no tool").logDescription, "could not be run: no tool")
    }

    func testAFailureWaitsInTheOfferQueueAsItsOwnDialog() {
        let first = GameOffer.programFailed(ProgramFailure(appId: "7", programTitle: "A", detail: ""))
        let other = GameOffer.programFailed(ProgramFailure(appId: "7", programTitle: "B", detail: ""))
        XCTAssertEqual(first.appId, "7")
        XCTAssertNotEqual(first.key, other.key)
    }
}
