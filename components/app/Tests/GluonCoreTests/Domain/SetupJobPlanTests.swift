import XCTest
@testable import GluonCore

final class SetupJobPlanTests: XCTestCase {
    private func ids(_ kind: JobKind, setDefault: Bool = false) -> [String] {
        SetupJobPlan.steps(for: kind, setDefault: setDefault).map(\.id)
    }

    func testInstallStepsOptionallyIncludeTheDefaultRow() {
        XCTAssertEqual(ids(.install), ["quit", "register", "enabler", "reopen"])
        XCTAssertEqual(ids(.install, setDefault: true), ["quit", "register", "enabler", "default", "reopen"])
    }

    func testRemovalStepsDependOnTheKind() {
        XCTAssertEqual(ids(.restore), ["quit", "remove", "reopen"])
        XCTAssertEqual(ids(.uninstall), ["quit", "remove", "files"])
        // The default choice only matters for the install.
        XCTAssertEqual(ids(.restore, setDefault: true), ids(.restore))
    }

    func testEveryRowStartsWaitingExceptTheDefaultRowHint() {
        let steps = SetupJobPlan.steps(for: .install, setDefault: true)
        XCTAssertEqual(steps.first { $0.id == JobStepID.setDefault }?.detail, L("Windows-only games"))
        for step in steps where step.id != JobStepID.setDefault {
            XCTAssertEqual(step.detail, L("Waiting"))
        }
    }

    func testTitlesAndRemovalFlag() {
        XCTAssertEqual(SetupJobPlan.title(for: .install), L("Setting up Gluon"))
        XCTAssertEqual(SetupJobPlan.title(for: .restore), L("Restoring Steam"))
        XCTAssertEqual(SetupJobPlan.title(for: .uninstall), L("Removing Gluon"))
        XCTAssertFalse(JobKind.install.isRemoval)
        XCTAssertTrue(JobKind.restore.isRemoval)
        XCTAssertTrue(JobKind.uninstall.isRemoval)
    }
}
