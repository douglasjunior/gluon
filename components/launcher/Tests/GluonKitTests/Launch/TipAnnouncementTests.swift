import XCTest
@testable import GluonKit

final class TipAnnouncementTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private var support: String { FileSystem.join(tmp, "support") }
    private let gta = ["SteamAppId": "271590"]

    private func announce(_ env: [String: String], dryRun: Bool = false) -> [[String]] {
        let recorder = CommandRecorder()
        TipAnnouncement.announce(env: env, appSupport: support, ops: testOps(dryRun: dryRun, stderr: { _ in },
                                                                       recorder: recorder))
        return recorder.commands
    }

    private func state() -> GameState { GameState.load(appSupport: support, appId: "271590") }

    func testTheStartRecordsTheTipsAndOpensGluonAppInTheBackground() {
        XCTAssertEqual(announce(gta), [["/usr/bin/open", "-g", "-b", GluonApp.bundleIdentifier]])
        XCTAssertEqual(state().pendingTips, ["windowed-mode", "rockstar-cloud-saves"])
    }

    func testADismissedTipIsNeitherPendingNorShownAgainButANewOneIs() {
        var dismissed = GameState()
        dismissed.dismissTips(["windowed-mode"])
        try! dismissed.save(appSupport: support, appId: "271590", ops: testOps(stderr: { _ in }))
        XCTAssertEqual(announce(gta), [["/usr/bin/open", "-g", "-b", GluonApp.bundleIdentifier]],
                       "the tip added later is shown to a user who dismissed the first")
        XCTAssertEqual(state().pendingTips, ["rockstar-cloud-saves"])
        XCTAssertEqual(state().dismissedTips, ["windowed-mode"])
        dismissed.dismissTips(["rockstar-cloud-saves"])
        try! dismissed.save(appSupport: support, appId: "271590", ops: testOps(stderr: { _ in }))
        XCTAssertEqual(announce(gta), [], "nothing left to show, Gluon.app stays closed")
        XCTAssertEqual(state().pendingTips, [])
    }

    func testAPendingTipTheUserHasSinceDismissedIsClearedAtTheNextStart() {
        var stale = GameState()
        stale.pendingTips = ["windowed-mode"]
        stale.dismissedTips = ["windowed-mode", "rockstar-cloud-saves"]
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
        // GTA V's quirk names arm64.
        let runtime = FileSystem.join(support, "runtimes/arm64")
        write(FileSystem.join(tmp, "cd/pfx", PrefixSlots.markerName), "arm64\n")
        write(FileSystem.join(tmp, "cd/pfx", PrefixSlots.bootMarkerName))
        write(FileSystem.join(runtime, "share/gluon/variant"), "arm64\n")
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
