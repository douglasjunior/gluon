import XCTest
@testable import GluonKit

final class RunSuggestionTests: XCTestCase {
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

    private func run(elapsed: TimeInterval = 5, status: Int32 = 1, log: String = "") -> RunSuggestionPolicy.Run {
        RunSuggestionPolicy.Run(elapsed: elapsed, status: status, logTail: log)
    }

    private let macOS26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
    private let macOS15 = OperatingSystemVersion(majorVersion: 15, minorVersion: 5, patchVersion: 0)

    /// A game with D3D9 and D3D10 that ran on `cx`, chosen by the default, on macOS 26.
    private func suggestion(_ edit: (inout GameState) -> Void = { _ in },
                            otherCauses: [RunSuggestionPolicy.OtherCause] = [],
                            requirement: RuntimeRequirement = .none,
                            variant: WineVariant = .cx, source: VariantResolver.Source = .settings, macOS: OperatingSystemVersion? = nil,
                            after run: RunSuggestionPolicy.Run? = nil) -> RunSuggestion? {
        let launch = RunSuggestionPolicy.Launch(game: game(edit), otherCauses: otherCauses,
                                                requirement: requirement, variant: variant,
                                                source: source, macOS: macOS ?? macOS26)
        return RunSuggestionPolicy.suggestion(for: launch, after: run ?? self.run())
    }

    // MARK: Policy

    func testALowerPathComesFirst() {
        XCTAssertEqual(suggestion(), .lowerDirectX(.d3d9))
        XCTAssertEqual(suggestion { $0.directX = [.d3d9, .d3d10, .d3d11] }, .lowerDirectX(.d3d10))
    }

    func testTheOtherRuntimeIsSuggestedWhenThereIsNoLowerPathToTry() {
        for edit: (inout GameState) -> Void in [{ $0.directX = [.d3d11] }, { $0.useLowerDirectX = true },
                                                  { $0.dismissedSuggestions = [.lowerDirectX(.d3d9)] }] {
            XCTAssertEqual(suggestion(edit), .variant(.arm64))
        }
        XCTAssertEqual(suggestion({ $0.directX = [.d3d11] }, variant: .arm64), .variant(.cx))
    }

    func testAQuirkTheDefaultOrTheFallbackMayBeReplaced() {
        for source in [VariantResolver.Source.quirk, .settings, .fallback] {
            XCTAssertEqual(suggestion({ $0.directX = [.d3d11] }, source: source), .variant(.arm64), "\(source)")
        }
    }

    func testARuntimeTheUserChoseIsNeverSecondGuessed() {
        for source in [VariantResolver.Source.runtimeRoot, .variable, .game] {
            XCTAssertNil(suggestion({ $0.directX = [.d3d11] }, source: source), "\(source)")
            XCTAssertEqual(suggestion(source: source), .lowerDirectX(.d3d9), "the lower path stays available")
        }
    }

    func testNoRuntimeThatThisMacOSCannotRun() {
        XCTAssertNil(suggestion({ $0.directX = [.d3d11] }, macOS: macOS15))
        XCTAssertEqual(suggestion({ $0.directX = [.d3d11] }, variant: .arm64, macOS: macOS15), .variant(.cx))
    }

    func testNoRuntimeForAGameWhoseDirect3DIsUnknown() {
        XCTAssertNil(suggestion { $0.directX = [] })
    }

    func testADeclinedSuggestionIsNotMadeAgain() {
        XCTAssertNil(suggestion { $0.dismissedSuggestions = [.lowerDirectX(.d3d9), .variant(.arm64)] })
        XCTAssertEqual(suggestion { $0.dismissedSuggestions = [.variant(.arm64)] }, .lowerDirectX(.d3d9))
    }

    func testADeclinedGenerationDoesNotBlockAnotherOne() {
        XCTAssertEqual(suggestion { $0.directX = [.d3d9, .d3d10, .d3d11]; $0.dismissedSuggestions = [.lowerDirectX(.d3d9)] },
                       .lowerDirectX(.d3d10))
    }

    func testNothingWhileASuggestionWaits() {
        XCTAssertNil(suggestion { $0.pendingSuggestion = .variant(.arm64) })
    }

    func testAKnownOtherCauseSuppressesEverySuggestion() {
        for cause in [RunSuggestionPolicy.OtherCause.legacyCompatNotPlaced] {
            XCTAssertNil(suggestion(otherCauses: [cause]))
            XCTAssertNil(suggestion({ $0.directX = [.d3d11] }, otherCauses: [cause]))
        }
    }

    func testARunThatAsksForDirect3D12OnALaunchArgumentIsOfferedNothingBecauseArm64CannotRunIt() {
        XCTAssertNil(suggestion({ $0.directX = [] }, requirement: .direct3D12))
        XCTAssertNil(suggestion({ $0.directX = [.d3d11] }, requirement: .direct3D12))
        XCTAssertNil(suggestion(requirement: .direct3D12), "a run that asks for D3D12 has no lower path to try")
    }

    func testAGameFoundOnlyByItsInstallFilesIsOfferedTheLowerPathThenArm64() {
        XCTAssertEqual(suggestion(requirement: .none), .lowerDirectX(.d3d9))
        XCTAssertEqual(suggestion({ $0.dismissedSuggestions = [.lowerDirectX(.d3d9)] }, requirement: .none),
                       .variant(.arm64))
    }

    func testAGameSetToD3DMetalIsOfferedItsLowerPathButNoRuntimeWithoutD3DMetal() {
        // The Witcher 3 (292030): its quirk sets D3DMetal, and its executable names Direct3D 10 and 11.
        let witcher: (inout GameState) -> Void = { $0.directX = [.d3d10, .d3d11] }
        XCTAssertEqual(suggestion(witcher, requirement: .d3dMetal, source: .quirk), .lowerDirectX(.d3d10))
        XCTAssertNil(suggestion({ $0.directX = [.d3d10, .d3d11]; $0.useLowerDirectX = true }, requirement: .d3dMetal),
                     "arm64 has no D3DMetal")
    }

    func testAnEarlyNonZeroExitCounts() {
        XCTAssertNotNil(suggestion(after: run(status: -11)))
    }

    func testACrashLineCountsEvenWithExitStatusZero() {
        for marker in ["Unhandled page fault on read access to 0x0", "wine: Unhandled exception 0xc0000005"] {
            XCTAssertNotNil(suggestion(after: run(status: 0, log: "fixme\n" + marker)))
        }
        XCTAssertNil(suggestion(after: run(status: 0, log: "err:module:fail")))
    }

    func testTheTimeLimitIsExclusive() {
        let limit = RunSuggestionPolicy.earlyExitSeconds
        XCTAssertNotNil(suggestion(after: run(elapsed: limit - 0.1)))
        XCTAssertNil(suggestion(after: run(elapsed: limit)))
        XCTAssertNil(suggestion(after: run(elapsed: 3600)))
    }

    func testACleanEarlyExitIsNotAFailure() {
        XCTAssertNil(suggestion(after: run(status: 0)))
    }

    // MARK: Recording

    private func context(source: VariantResolver.Source) -> Context {
        Context(root: FileSystem.join(tmp, "runtime"),
                env: ["GLUON_APP_SUPPORT": support, "HOME": tmp, "SteamAppId": "7670"], variant: .cx,
                variantSource: source, login: "tester")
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

    private func afterRun(_ launched: GameState, ctxSource: VariantResolver.Source = .fallback, otherCauses: [RunSuggestionPolicy.OtherCause] = [], elapsed: TimeInterval = 5, status: Int32 = 1,
                          log: String = "", effects: inout Effects) {
        var commands: [[String]] = []
        var messages: [String] = []
        let ops = testOps(macOS: macOS26, stderr: { messages.append($0) }, runner: { cmd, _, _ in
            commands.append(cmd)
            return 0
        })
        let start = RunSuggestionRecorder.Start(game: launched, otherCauses: otherCauses, logPath: logFile(log))
        RunSuggestionRecorder.afterRun(start, elapsed: elapsed, status: status, ctx: context(source: ctxSource), ops: ops)
        effects = Effects(commands: commands, messages: messages)
    }

    private func save(_ state: GameState) {
        try! state.save(appSupport: support, appId: "7670", ops: testOps(stderr: { _ in }))
    }

    func testAfterRunRecordsTheSuggestionAndOpensTheAppInTheBackground() {
        save(game())
        var effects = Effects()
        afterRun(game(), effects: &effects)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7670").pendingSuggestion, .lowerDirectX(.d3d9))
        XCTAssertEqual(effects.commands, [["/usr/bin/open", "-g", "-b", GluonApp.bundleIdentifier]])
        XCTAssertEqual(effects.messages.count, 1)
        XCTAssertTrue(effects.messages[0].hasPrefix("gluon: "))
        XCTAssertTrue(effects.messages[0].contains("lowerDirectX:9"))
        XCTAssertFalse(effects.messages[0].contains("Direct3D 10"), "the notice must not blame a generation")
    }

    func testAfterRunReadsACrashLineFromTheLogEvenWithExitStatusZero() {
        save(game())
        var effects = Effects()
        afterRun(game(), status: 0, log: "fixme\nUnhandled page fault on read access", effects: &effects)
        XCTAssertNotNil(GameState.load(appSupport: support, appId: "7670").pendingSuggestion)
    }

    func testAfterRunRecordsTheOtherRuntimeWhenThereIsNoLowerPath() {
        let single = game { $0.directX = [.d3d11] }
        save(single)
        var effects = Effects()
        afterRun(single, ctxSource: .quirk, effects: &effects)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7670").pendingSuggestion, .variant(.arm64))
        XCTAssertTrue(effects.messages[0].contains("variant:arm64"))
    }

    func testAfterRunKeepsTheUsersRuntime() {
        let single = game { $0.directX = [.d3d11] }
        save(single)
        var effects = Effects()
        afterRun(single, ctxSource: .game, effects: &effects)
        XCTAssertNil(GameState.load(appSupport: support, appId: "7670").pendingSuggestion)
        XCTAssertEqual(effects.commands, [])
    }

    func testAfterRunChangesNothingWhenTheRunDoesNotQualify() {
        save(game())
        var effects = Effects()
        afterRun(game(), elapsed: 600, effects: &effects)
        afterRun(game(), otherCauses: [.legacyCompatNotPlaced], effects: &effects)
        XCTAssertNil(GameState.load(appSupport: support, appId: "7670").pendingSuggestion)
        XCTAssertEqual(effects.commands, [])
        XCTAssertEqual(effects.messages, [])
    }

    func testAfterRunKeepsTheFieldsTheAppSavedDuringTheRun() {
        var onDisk = game()
        onDisk.variant = .cx
        onDisk.dismissedSuggestions = [.variant(.arm64)]
        save(onDisk)
        var effects = Effects()
        afterRun(game(), effects: &effects)
        let state = GameState.load(appSupport: support, appId: "7670")
        XCTAssertEqual(state.pendingSuggestion, .lowerDirectX(.d3d9))
        XCTAssertEqual(state.variant, .cx)
        XCTAssertEqual(state.dismissedSuggestions, [.variant(.arm64)])
    }

    func testAfterRunDecidesOnTheAnswersTheAppSavedDuringTheRun() {
        save(game { $0.dismissedSuggestions = [.lowerDirectX(.d3d9)] })
        var effects = Effects()
        afterRun(game(), effects: &effects)
        XCTAssertEqual(GameState.load(appSupport: support, appId: "7670").pendingSuggestion, .variant(.arm64),
                       "the lower path was declined while the game ran")
        save(game { $0.useLowerDirectX = true; $0.pendingSuggestion = nil; $0.dismissedSuggestions = [.variant(.arm64)] })
        afterRun(game(), effects: &effects)
        XCTAssertNil(GameState.load(appSupport: support, appId: "7670").pendingSuggestion)
    }

    func testAfterRunDoesNotRepeatAPendingSuggestion() {
        save(game { $0.pendingSuggestion = .lowerDirectX(.d3d9) })
        var effects = Effects()
        afterRun(game { $0.pendingSuggestion = .lowerDirectX(.d3d9) }, effects: &effects)
        XCTAssertEqual(effects.commands, [])
    }

    func testDryRunOpensNothing() {
        let ops = testOps(dryRun: true, stderr: { _ in })
        ops.openGluonApp(background: true)
        ops.openGluonApp(background: false)
        XCTAssertEqual(ops.actions, ["exec /usr/bin/open -g -b io.github.douglasjunior.gluon",
                                     "exec /usr/bin/open -b io.github.douglasjunior.gluon"])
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
