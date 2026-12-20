import XCTest
@testable import GluonKit

final class GameTipTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private var support: String { FileSystem.join(tmp, "support") }
    private let gta = ["SteamAppId": "271590"]

    private func announce(_ env: [String: String], dryRun: Bool = false) -> [[String]] {
        let recorder = CommandRecorder()
        GameTips.announce(env: env, appSupport: support, ops: testOps(dryRun: dryRun, stderr: { _ in },
                                                                       recorder: recorder))
        return recorder.commands
    }

    private func state() -> GameState { GameState.load(appSupport: support, appId: "271590") }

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

    func testTheStartRecordsTheTipsAndOpensGluonAppInTheBackground() {
        XCTAssertEqual(announce(gta), [["/usr/bin/open", "-g", "-b", GluonApp.bundleIdentifier]])
        XCTAssertEqual(state().pendingTips, ["windowed-mode"])
    }

    func testADismissedTipIsNeitherPendingNorShownAgainButANewOneIs() {
        var dismissed = GameState()
        dismissed.dismissTips(["windowed-mode"])
        try! dismissed.save(appSupport: support, appId: "271590", ops: testOps(stderr: { _ in }))
        XCTAssertEqual(announce(gta), [], "nothing to show, Gluon.app stays closed")
        XCTAssertEqual(state().pendingTips, [])
        XCTAssertEqual(state().dismissedTips, ["windowed-mode"])
    }

    func testAPendingTipTheUserHasSinceDismissedIsClearedAtTheNextStart() {
        var stale = GameState()
        stale.pendingTips = ["windowed-mode"]
        stale.dismissedTips = ["windowed-mode"]
        try! stale.save(appSupport: support, appId: "271590", ops: testOps(stderr: { _ in }))
        XCTAssertEqual(announce(gta), [])
        XCTAssertEqual(state().pendingTips, [])
    }

    func testQuirksOffAGameWithoutTipsAndADryRunChangeNothing() {
        XCTAssertEqual(announce(gta.merging(["GLUON_NO_QUIRKS": "1"]) { $1 }), [])
        XCTAssertEqual(announce(["SteamAppId": "1"]), [])
        XCTAssertFalse(FileSystem.exists(FileSystem.join(support, "games")))
        let dry = announce(gta, dryRun: true)
        XCTAssertEqual(dry, [], "a dry run only records the action")
        XCTAssertEqual(state().pendingTips, [])
    }

    func testTheTipsRoundTripThroughTheGameFileAndTheLauncherOwnsOnlyThePendingOnes() throws {
        var state = GameState()
        state.pendingTips = ["a"]
        state.dismissedTips = ["b", "c"]
        let decoded = GameState.decode(try state.encoded())
        XCTAssertEqual(decoded, state)
        var other = GameState()
        other.takeLauncherFields(from: state)
        XCTAssertEqual(other.pendingTips, ["a"])
        XCTAssertEqual(other.dismissedTips, [], "the dismissals are Gluon.app's")
    }

    func testTheGameStartsWhetherOrNotGluonAppOpens() {
        let env = ["HOME": FileSystem.join(tmp, "home"), "GLUON_APP_SUPPORT": support, "SteamAppId": "271590",
                   "SteamGameId": "271590", "STEAM_COMPAT_DATA_PATH": FileSystem.join(tmp, "cd")]
        let runtime = FileSystem.join(support, "runtimes/cx")
        write(FileSystem.join(runtime, "share/gluon/variant"), "cx\n")
        write(FileSystem.join(runtime, "bin/wine"), "#!/bin/sh\necho started > \"\(tmp)/started\"\n")
        chmod(FileSystem.join(runtime, "bin/wine"), 0o755)
        let recorder = CommandRecorder()
        let rc = Launcher.main(argv: ["gluon", "waitforexitandrun", "/g/PlayGTAV.exe"], env: env,
                               ops: testOps(stderr: { _ in }, recorder: recorder))
        XCTAssertEqual(rc, 0)
        XCTAssertTrue(FileSystem.exists(FileSystem.join(tmp, "started")))
        XCTAssertTrue(recorder.commands.contains(["/usr/bin/open", "-g", "-b", GluonApp.bundleIdentifier]))
    }
}
