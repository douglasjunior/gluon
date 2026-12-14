import XCTest
@testable import GluonCore

final class SetupJobPlanTests: XCTestCase {
    func testInstallGetsTheRuntimeBeforeQuittingSteamAndOptionallySetsTheDefault() {
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .install, setDefault: false),
                       ["runtime", "quit", "legacycompat", "register", "enabler", "reopen"])
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .install, setDefault: true),
                       ["runtime", "quit", "legacycompat", "register", "enabler", "default", "reopen"])
    }

    func testRemovalStepsDependOnTheKind() {
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .restore, setDefault: false), ["quit", "remove", "reopen"])
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .uninstall, setDefault: false), ["quit", "remove", "files"])
        // The default choice only matters for the install.
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .restore, setDefault: true),
                       SetupJobPlan.stepIDs(for: .restore, setDefault: false))
    }

    func testRemovalFlag() {
        XCTAssertFalse(JobKind.install.isRemoval)
        XCTAssertTrue(JobKind.restore.isRemoval)
        XCTAssertTrue(JobKind.uninstall.isRemoval)
    }

    func testCancellingUndoesOnlyAnInstallThatReachedSteam() {
        XCTAssertEqual(SetupJobPlan.cancelOutcome(for: .install, steamTouched: false), .connect,
                       "cancelled during the download: Steam was not touched")
        XCTAssertEqual(SetupJobPlan.cancelOutcome(for: .install, steamTouched: true), .undoThenConnect)
        for kind in [JobKind.restore, .uninstall] {
            XCTAssertEqual(SetupJobPlan.cancelOutcome(for: kind, steamTouched: true), .home)
            XCTAssertEqual(SetupJobPlan.cancelOutcome(for: kind, steamTouched: false), .home)
        }
    }
}
