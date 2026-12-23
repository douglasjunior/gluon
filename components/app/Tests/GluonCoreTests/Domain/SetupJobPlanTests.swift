import XCTest
@testable import GluonCore

final class SetupJobPlanTests: XCTestCase {
    func testInstallGetsTheRuntimeBeforeQuittingSteamAndOptionallySetsTheDefault() {
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .install, setDefault: false),
                       ["runtime", "quit", "legacycompat", "register", "enabler", "reopen"])
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .install, setDefault: true),
                       ["runtime", "quit", "legacycompat", "register", "enabler", "default", "reopen"])
    }

    func testTryOutGetsTheRuntimeThenOpensSteamWithGluon() {
        XCTAssertEqual(SetupJobPlan.stepIDs(for: .tryOut, setDefault: true), ["runtime", "quit", "legacycompat", "open"],
                       "Steam.app is not changed; the default goes with the launch")
    }

    func testTheFirstSteamStepFollowsTheRuntimeAndQuit() {
        XCTAssertEqual(SetupJobPlan.firstSteamStep(for: .install), "legacycompat")
        XCTAssertEqual(SetupJobPlan.firstSteamStep(for: .tryOut), "legacycompat")
        XCTAssertEqual(SetupJobPlan.firstSteamStep(for: .restore), "remove")
        XCTAssertEqual(SetupJobPlan.firstSteamStep(for: .uninstall), "remove")
    }

    func testOnlyAnInstallOffersRestoreInsteadOfBackAfterAFailure() {
        XCTAssertNil(SetupJobPlan.exitAfterFailure(for: .install))
        XCTAssertEqual(SetupJobPlan.exitAfterFailure(for: .tryOut), .connect)
        XCTAssertEqual(SetupJobPlan.exitAfterFailure(for: .restore), .home)
        XCTAssertEqual(SetupJobPlan.exitAfterFailure(for: .uninstall), .home)
        XCTAssertEqual(SetupJobPlan.uninterruptibleSteps, ["enabler", "open"])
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
        XCTAssertFalse(JobKind.tryOut.isRemoval)
        XCTAssertTrue(JobKind.tryOut.isSetup)
        XCTAssertTrue(JobKind.restore.isRemoval)
        XCTAssertTrue(JobKind.uninstall.isRemoval)
    }

    func testCancellingUndoesOnlyAnInstallThatReachedSteam() {
        XCTAssertEqual(SetupJobPlan.cancelOutcome(for: .install, steamTouched: false), .connect,
                       "cancelled during the download: Steam was not touched")
        XCTAssertEqual(SetupJobPlan.cancelOutcome(for: .install, steamTouched: true), .undoThenConnect)
        XCTAssertEqual(SetupJobPlan.cancelOutcome(for: .tryOut, steamTouched: true), .connect,
                       "a try-out never changes Steam.app")
        for kind in [JobKind.restore, .uninstall] {
            XCTAssertEqual(SetupJobPlan.cancelOutcome(for: kind, steamTouched: true), .home)
            XCTAssertEqual(SetupJobPlan.cancelOutcome(for: kind, steamTouched: false), .home)
        }
    }

    func testCancellingASetupOverAWorkingOneUndoesNothing() {
        for kind in [JobKind.install, .tryOut] {
            XCTAssertEqual(SetupJobPlan.cancelOutcome(for: kind, steamTouched: true, reinstall: true), .home)
        }
    }

    func testSettingUpAgainTakesTheOneRuntimeThatIsInstalled() {
        XCTAssertEqual(SetupJobPlan.runtimeToSetUpAgainWith([.arm64]), .arm64)
        XCTAssertNil(SetupJobPlan.runtimeToSetUpAgainWith([.cx, .arm64]), "the user says which")
        XCTAssertNil(SetupJobPlan.runtimeToSetUpAgainWith([]))
    }

    func testOnlyJobsThatEndByReopeningSteamSayTheyReopenIt() {
        XCTAssertTrue(SetupJobPlan.reopensSteam(for: .install))
        XCTAssertTrue(SetupJobPlan.reopensSteam(for: .restore))
        XCTAssertFalse(SetupJobPlan.reopensSteam(for: .uninstall), "an uninstall leaves Steam closed")
    }
}
