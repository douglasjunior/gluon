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
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), after: run()))
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), after: run(status: -11)))
    }

    func testACrashLineCountsEvenWithExitStatusZero() {
        for marker in ["Unhandled page fault on read access to 0x0", "wine: Unhandled exception 0xc0000005"] {
            XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), after: run(status: 0, log: "fixme\n" + marker)))
        }
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), after: run(status: 0, log: "err:module:fail")))
    }

    func testTheTimeLimitIsExclusive() {
        let limit = FailedRunSuggestion.earlyExitSeconds
        XCTAssertTrue(FailedRunSuggestion.shouldSuggest(game(), after: run(elapsed: limit - 0.1)))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), after: run(elapsed: limit)))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), after: run(elapsed: 3600)))
    }

    func testACleanEarlyExitIsNotAFailure() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game(), after: run(status: 0)))
    }

    func testNoSuggestionWithoutALowerPath() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.directX = [.d3d11] }, after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(GameState(), after: run()))
    }

    func testNoSuggestionOnceChosenDismissedOrAlreadyPending() {
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.useLowerDirectX = true }, after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.suggestionDismissed = true }, after: run()))
        XCTAssertFalse(FailedRunSuggestion.shouldSuggest(game { $0.suggestionPending = true }, after: run()))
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
        Context(root: root, env: ["GLUON_APP_SUPPORT": support, "HOME": tmp], variant: .codeWeavers, login: "tester")
    }

    private struct Effects {
        var commands: [[String]] = []
        var messages: [String] = []
    }

    private func offer(_ run: FailedRunSuggestion.Run, root: String, effects: inout Effects) {
        var commands: [[String]] = []
        var messages: [String] = []
        let ops = Ops(stderr: { messages.append($0) }, runner: { cmd, _, _ in
            commands.append(cmd)
            return 0
        })
        FailedRunSuggestion.offer(after: run, appId: "7670", ctx: context(root: root), ops: ops)
        effects = Effects(commands: commands, messages: messages)
    }

    private func save(_ state: GameState) {
        try! state.save(appSupport: support, appId: "7670", ops: Ops(stderr: { _ in }))
    }

    func testOfferRecordsTheSuggestionAndOpensTheAppInTheBackground() {
        save(game())
        var effects = Effects()
        offer(run(), root: "/Applications/Gluon.app/Contents/Resources/runtime", effects: &effects)
        XCTAssertTrue(GameState.load(appSupport: support, appId: "7670").suggestionPending)
        XCTAssertEqual(effects.commands, [["/usr/bin/open", "-g", "/Applications/Gluon.app"]])
        XCTAssertEqual(effects.messages.count, 1)
        XCTAssertTrue(effects.messages[0].hasPrefix("gluon: "))
    }

    func testOfferOutsideAnAppOnlyRecordsAndSaysSo() {
        save(game())
        var effects = Effects()
        offer(run(), root: FileSystem.join(tmp, "dist/gluon"), effects: &effects)
        XCTAssertTrue(GameState.load(appSupport: support, appId: "7670").suggestionPending)
        XCTAssertEqual(effects.commands, [])
        XCTAssertEqual(effects.messages.count, 2)
    }

    func testOfferChangesNothingWhenTheRunDoesNotQualify() {
        save(game())
        var effects = Effects()
        offer(run(elapsed: 600), root: "/Applications/Gluon.app/Contents/Resources/runtime", effects: &effects)
        XCTAssertFalse(GameState.load(appSupport: support, appId: "7670").suggestionPending)
        XCTAssertEqual(effects.commands, [])
        XCTAssertEqual(effects.messages, [])
    }

    func testOfferIsNotRepeatedForAPendingSuggestion() {
        save(game { $0.suggestionPending = true })
        var effects = Effects()
        offer(run(), root: "/Applications/Gluon.app/Contents/Resources/runtime", effects: &effects)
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
