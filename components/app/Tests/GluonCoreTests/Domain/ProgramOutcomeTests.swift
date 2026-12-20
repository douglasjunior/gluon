import XCTest
@testable import GluonCore

final class ProgramOutcomeTests: XCTestCase {
    private func failure(_ outcome: ProgramOutcome) -> ProgramFailure? { ProgramFailure.of(outcome, title: "Launcher") }

    func testALauncherThatCannotRunIsAFailureWithItsReason() {
        XCTAssertEqual(failure(.couldNotStart("no tool")), ProgramFailure(programTitle: "Launcher", detail: "no tool"))
    }

    func testAnErrorRightAfterTheStartIsAFailureWithTheLastLines() {
        let tail = (1...7).map { "line \($0)" }
        XCTAssertEqual(failure(.exited(status: 1, seconds: 2, tail: tail))?.detail,
                       "line 3\nline 4\nline 5\nline 6\nline 7")
    }

    func testAnErrorStatusAfterTheStartWindowIsTheProgramsOwn() {
        XCTAssertNil(failure(.exited(status: 1, seconds: ProgramFailure.startWindow, tail: ["x"])))
        XCTAssertNil(failure(.exited(status: 1, seconds: 3600, tail: [])))
    }

    func testASuccessfulEndIsNeverAFailure() {
        XCTAssertNil(failure(.exited(status: 0, seconds: 0.1, tail: [])))
    }
}
