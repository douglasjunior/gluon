import XCTest
@testable import GluonKit

final class FailedRunSuggestionTests: XCTestCase {
    var tmp = ""
    var support = ""
    override func setUp() {
        tmp = makeTemp()
        support = FileSystem.join(tmp, "support")
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func game(_ edit: (inout GameState) -> Void = { _ in }) -> GameState {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        edit(&state)
        return state
    }

    private func run(elapsed: TimeInterval = 5, status: Int32 = 1, log: String = "") -> FailedRunSuggestion.Run {
        FailedRunSuggestion.Run(elapsed: elapsed, status: status, logTail: log)
    }

    // MARK: Decision

    func testAnEarlyNonZeroExitSuggestsTheLowerPath() {
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run()))
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(status: -11)))
    }

    func testACrashLineCountsEvenWithExitStatusZero() {
        for marker in ["Unhandled page fault on read access to 0x0", "wine: Unhandled exception 0xc0000005"] {
            XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(status: 0, log: "fixme\n" + marker)))
        }
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(status: 0, log: "err:module:fail")))
    }

    func testTheTimeLimitIsExclusive() {
        let limit = FailedRunSuggestion.earlyExitSeconds
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(elapsed: limit - 0.1)))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(elapsed: limit)))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(elapsed: 3600)))
    }

    func testACleanEarlyExitIsNotAFailure() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run(status: 0)))
    }

    func testNoSuggestionWithoutALowerPath() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.directX = [.d3d11] }, otherCauses: [], after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(GameState(), otherCauses: [], after: run()))
    }

    func testNoSuggestionOnceChosenDismissedOrAlreadyPending() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.useLowerDirectX = true }, otherCauses: [], after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.suggestionDismissed = true }, otherCauses: [], after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.suggestionPending = true }, otherCauses: [], after: run()))
    }

    func testAKnownNonDirectXCauseSuppressesTheOffer() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [.legacyCompatNotPlaced], after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [.d3d12Routed(reason: "Engine/d3d12core.dll")],
                                                         after: run()))
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), otherCauses: [], after: run()))
    }

    // MARK: Gluon.app

    func testTheAppIsFoundFromTheRuntimeInsideIt() {
        XCTAssertEqual(FailedRunSuggestion.gluonApp(runtimeRoot: "/Applications/Gluon.app/Contents/Resources/runtime"),
                       "/Applications/Gluon.app")
        XCTAssertNil(FailedRunSuggestion.gluonApp(runtimeRoot: "/Users/me/gluon/dist/gluon"))
        XCTAssertNil(FailedRunSuggestion.gluonApp(runtimeRoot: "/Contents/Resources/runtime"))
    }

    // MARK: Offer

    private func context(root: String) -> Context {
        Context(root: root, env: ["GLUON_APP_SUPPORT": support, "HOME": tmp, "SteamAppId": "7670"], variant: .codeWeavers, login: "tester")
    }

    private struct Effects {
        var commands: [[String]] = []
        var messages: [String] = []
    }

    private func logFile(_ text: String) -> String {
        let path = FileSystem.join(tmp, "last-run.log")
        write(path, text)
        return path
    }

    private func afterRun(_ launched: GameState, otherCauses: [FailedRunSuggestion.OtherCause] = [], elapsed: TimeInterval = 5, status: Int32 = 1,
                          log: String = "", root: String, effects: inout Effects) {
        var commands: [[String]] = []
        var messages: [String] = []
        let ops = Ops(stderr: { messages.append($0) }, runner: { cmd, _, _ in
            commands.append(cmd)
            return 0
        })
        let start = FailedRunSuggestion.Start(game: launched, otherCauses: otherCauses, logPath: logFile(log))
        FailedRunSuggestion.afterRun(start, elapsed: elapsed, status: status, ctx: context(root: root), ops: ops)
        effects = Effects(commands: commands, messages: messages)
    }

    private let appRoot = "/Applications/Gluon.app/Contents/Resources/runtime"

    private func save(_ state: GameState) {
        try! state.save(appSupport: support, appId: "7670", ops: Ops(stderr: { _ in }))
    }

    func testAfterRunRecordsTheSuggestionAndOpensTheAppInTheBackground() {
        save(game())
        var effects = Effects()
        afterRun(game(), root: appRoot, effects: &effects)
        XCTAssertTrue(GameState.load(appSupport: support, appId: "7670").suggestionPending)
        XCTAssertEqual(effects.commands, [["/usr/bin/open", "-g", "/Applications/Gluon.app"]])
        XCTAssertEqual(effects.messages.count, 1)
        XCTAssertTrue(effects.messages[0].hasPrefix("gluon: "))
        XCTAssertFalse(effects.messages[0].contains("Direct3D 10"), "the offer must not blame a generation")
    }

    func testAfterRunReadsACrashLineFromTheLogEvenWithExitStatusZero() {
        save(game())
        var effects = Effects()
        afterRun(game(), status: 0, log: "fixme\nUnhandled page fault on read access", root: appRoot, effects: &effects)
        XCTAssertTrue(GameState.load(appSupport: support, appId: "7670").suggestionPending)
    }

    func testAfterRunOutsideAnAppOnlyRecordsAndSaysSo() {
        save(game())
        var effects = Effects()
        afterRun(game(), root: FileSystem.join(tmp, "dist/gluon"), effects: &effects)
        XCTAssertTrue(GameState.load(appSupport: support, appId: "7670").suggestionPending)
        XCTAssertEqual(effects.commands, [])
        XCTAssertEqual(effects.messages.count, 2)
    }

    func testAfterRunChangesNothingWhenTheRunDoesNotQualify() {
        save(game())
        var effects = Effects()
        afterRun(game(), elapsed: 600, root: appRoot, effects: &effects)
        afterRun(game(), otherCauses: [.d3d12Routed(reason: "x")], root: appRoot, effects: &effects)
        XCTAssertFalse(GameState.load(appSupport: support, appId: "7670").suggestionPending)
        XCTAssertEqual(effects.commands, [])
        XCTAssertEqual(effects.messages, [])
    }

    func testAfterRunKeepsTheFieldsTheAppSavedDuringTheRun() {
        var onDisk = game()
        onDisk.exe = "/games/other.exe"
        save(onDisk)
        var effects = Effects()
        afterRun(game(), root: appRoot, effects: &effects)
        let state = GameState.load(appSupport: support, appId: "7670")
        XCTAssertTrue(state.suggestionPending)
        XCTAssertEqual(state.exe, "/games/other.exe")
    }

    func testAfterRunDoesNotRepeatAPendingSuggestion() {
        save(game { $0.suggestionPending = true })
        var effects = Effects()
        afterRun(game { $0.suggestionPending = true }, root: appRoot, effects: &effects)
        XCTAssertEqual(effects.commands, [])
    }

    func testDryRunOpensNothing() {
        let ops = Ops(dryRun: true, stderr: { _ in })
        ops.openInBackground("/Applications/Gluon.app")
        XCTAssertEqual(ops.actions, ["exec /usr/bin/open -g /Applications/Gluon.app"])
    }

    // MARK: Log tail

    func testReadTailReturnsTheEndOfALongFileAndAllOfAShortOne() {
        let path = FileSystem.join(tmp, "log")
        write(path, "0123456789")
        XCTAssertEqual(String(decoding: FileSystem.readTail(path, limit: 4) ?? [], as: UTF8.self), "6789")
        XCTAssertEqual(String(decoding: FileSystem.readTail(path, limit: 100) ?? [], as: UTF8.self), "0123456789")
        XCTAssertNil(FileSystem.readTail(FileSystem.join(tmp, "missing"), limit: 4))
    }
}
