import XCTest
@testable import GluonKit

final class GameStateTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func sample() -> GameState {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        state.exe = "/games/BioShock/Builds/Release/BioShock.exe"
        state.exeMtime = 1_700_000_000.5
        state.useLowerDirectX = true
        state.pendingSuggestion = .variant(.arm64)
        state.dismissedSuggestions = [.lowerDirectX(.d3d9), .variant(.cx)]
        state.variant = .arm64
        state.pendingRuntime = RuntimeRequest(variant: .arm64, reason: .needsD3D12)
        state.requirement = .direct3D12
        state.usesD3DMetal = true
        state.launchOptionsVariant = .cx
        return state
    }

    /// A game executable whose bytes name the given DLLs.
    private func makeExe(_ dlls: [String], mtime: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> String {
        let path = FileSystem.join(tmp, "game", "Game.exe")
        write(path, "MZ\0PE\0\0" + dlls.map { $0 + ".dll\0" }.joined(), mtime: mtime)
        return path
    }

    private func refresh(_ exe: String, appId: String = "7670", ops: Ops = testOps(stderr: { _ in })) -> GameState? {
        GameState.refreshed(appSupport: tmp, appId: appId, program: exe, ops: ops)
    }

    private var saved: GameState { GameState.load(appSupport: tmp, appId: "7670") }

    func testSaveAndLoadRoundTrip() throws {
        let state = sample()
        try state.save(appSupport: tmp, appId: "7670", ops: testOps(stderr: { _ in }))
        XCTAssertTrue(FileSystem.isFile(FileSystem.join(tmp, "games", "7670.json")))
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), state)
    }

    func testDryRunReportsTheWriteAndSavesNothing() throws {
        let ops = testOps(dryRun: true, stderr: { _ in })
        try sample().save(appSupport: tmp, appId: "7670", ops: ops)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "games")))
        XCTAssertTrue(ops.actions.contains("write " + FileSystem.join(tmp, "games", "7670.json")))
    }

    func testMissingDamagedAndWronglyTypedFilesGiveDefaults() {
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), GameState())
        write(FileSystem.join(tmp, "games", "7670.json"), "{")
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), GameState())
        write(FileSystem.join(tmp, "games", "7670.json"),
              #"{"directX": "9", "useLowerDirectX": "yes", "pendingSuggestion": 1, "dismissedSuggestions": "x", "exe": 5, "extra": true}"#)
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), GameState())
        write(FileSystem.join(tmp, "games", "7670.json"), #"{"variant": "upstream", "pendingRuntime": 1}"#)
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), GameState())
    }

    func testUnknownGenerationsAreDroppedAndTheRestKept() {
        write(FileSystem.join(tmp, "games", "5.json"), #"{"directX": [11, 9, 9, 12, 8], "useLowerDirectX": true}"#)
        let state = GameState.load(appSupport: tmp, appId: "5")
        XCTAssertEqual(state.directX, [.d3d9, .d3d11])
        XCTAssertTrue(state.useLowerDirectX)
    }

    func testOnlyNumericAppIdsHaveAFile() throws {
        for bad in ["", "default", "../x", "12a", "١٢"] {
            XCTAssertFalse(GameState.isValid(appId: bad), bad)
            try sample().save(appSupport: tmp, appId: bad, ops: testOps(stderr: { _ in }))
        }
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "games")))
        XCTAssertEqual(GameState.appId(fileName: "7670.json"), "7670")
        XCTAssertNil(GameState.appId(fileName: "7670.json.tmp"))
        XCTAssertNil(GameState.appId(fileName: "notes.json"))
    }

    func testPathsOfTheLowerGeneration() {
        var state = GameState()
        XCTAssertFalse(state.hasLowerPath)
        XCTAssertNil(state.lower)
        state.directX = [.d3d11]
        XCTAssertFalse(state.hasLowerPath)
        XCTAssertEqual(state.preferred, .d3d11)
        XCTAssertNil(state.lower)
        state.directX = [.d3d9, .d3d10, .d3d11]
        XCTAssertTrue(state.hasLowerPath)
        XCTAssertEqual(state.preferred, .d3d11)
        XCTAssertEqual(state.lower, .d3d10)
    }

    func testHiddenOnlyWhenChosenAndThereIsALowerPath() {
        var state = GameState()
        state.directX = [.d3d9, .d3d10]
        XCTAssertNil(state.hidden)
        state.useLowerDirectX = true
        XCTAssertEqual(state.hidden, .d3d10)
        state.directX = [.d3d10]
        XCTAssertNil(state.hidden)
    }

    // MARK: refreshed

    func testRefreshRecordsTheGenerationsTheExeNames() {
        let exe = makeExe(["d3d9", "d3d10"])
        let state = refresh(exe)
        XCTAssertEqual(state?.directX, [.d3d9, .d3d10])
        XCTAssertEqual(saved, state)
        XCTAssertEqual(saved.exe, FileSystem.absolutePath(exe))
        XCTAssertFalse(saved.useLowerDirectX)
    }

    func testRefreshKeepsTheUsersChoiceAndRescansOnlyWhenTheExeChanged() throws {
        let exe = makeExe(["d3d9", "d3d10"])
        _ = refresh(exe)
        var chosen = saved
        chosen.useLowerDirectX = true
        try chosen.save(appSupport: tmp, appId: "7670", ops: testOps(stderr: { _ in }))

        // Same path and mtime: not scanned again, even though the bytes differ.
        write(exe, "MZ d3d11.dll", mtime: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(refresh(exe)?.directX, [.d3d9, .d3d10])

        // A new mtime scans again and keeps the choice.
        write(exe, "MZ d3d9.dll d3d11.dll", mtime: Date(timeIntervalSince1970: 1_700_000_100))
        let rescanned = refresh(exe)
        XCTAssertEqual(rescanned?.directX, [.d3d9, .d3d11])
        XCTAssertEqual(rescanned?.useLowerDirectX, true)
        XCTAssertEqual(saved, rescanned)
    }

    func testNeedsScanWhenThePathOrTheModificationTimeDiffers() {
        var state = GameState()
        state.exe = "/g/a.exe"
        state.exeMtime = 5
        XCTAssertFalse(state.needsScan(exe: "/g/a.exe", mtime: 5))
        XCTAssertTrue(state.needsScan(exe: "/g/a.exe", mtime: 6))
        XCTAssertTrue(state.needsScan(exe: "/g/b.exe", mtime: 5))
        XCTAssertTrue(GameState().needsScan(exe: "/g/a.exe", mtime: 0))
    }

    func testRefreshDescribesNothingWithoutAGameOnDisk() {
        let exe = makeExe(["d3d9", "d3d10"])
        XCTAssertNil(refresh(FileSystem.join(tmp, "nope.exe")))
        XCTAssertNil(refresh(exe, appId: ""))
        XCTAssertNil(refresh(exe, appId: "../x"))
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "games")))
    }

    func testDryRunRefreshWritesNothing() {
        let ops = testOps(dryRun: true, stderr: { _ in })
        XCTAssertEqual(refresh(makeExe(["d3d9", "d3d10"]), ops: ops)?.directX, [.d3d9, .d3d10])
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "games")))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("write ") && $0.hasSuffix("games/7670.json") })
    }

    func testSuggestionsAreWrittenAsReadableSortedTokens() throws {
        let json = String(decoding: try sample().encoded(), as: UTF8.self)
        XCTAssertTrue(json.contains(#""pendingSuggestion" : "variant:arm64""#), json)
        let cx = try XCTUnwrap(json.range(of: "variant:cx")), lower = try XCTUnwrap(json.range(of: "lowerDirectX:9"))
        XCTAssertLessThan(lower.lowerBound, cx.lowerBound)
        XCTAssertFalse(json.contains("suggestionPending"))
    }

    func testARuntimeRequestKeepsItsReasonAndTheRequirement() throws {
        let json = String(decoding: try sample().encoded(), as: UTF8.self)
        XCTAssertTrue(json.contains(#""reason" : "needsD3D12""#), json)
        XCTAssertTrue(json.contains(#""requirement" : "direct3D12""#), json)
        for reason in [RuntimeRequest.Reason.variantChosen, .needsD3D12, .needsD3DMetal] {
            write(FileSystem.join(tmp, "games", "5.json"),
                  #"{"pendingRuntime": {"variant": "cx", "reason": "\#(reason.rawValue)"}}"#)
            XCTAssertEqual(GameState.load(appSupport: tmp, appId: "5").pendingRuntime,
                           RuntimeRequest(variant: .cx, reason: reason))
        }
    }

    func testARuntimeRequestWithoutAKnownRuntimeOrReasonIsDropped() {
        func load(_ json: String) -> GameState {
            write(FileSystem.join(tmp, "games", "5.json"), json)
            return GameState.load(appSupport: tmp, appId: "5")
        }
        XCTAssertNil(load(#"{"pendingRuntime": {"variant": "arm64"}}"#).pendingRuntime)
        XCTAssertNil(load(#"{"pendingRuntime": {"variant": "arm64", "reason": "later"}}"#).pendingRuntime)
        XCTAssertNil(load(#"{"pendingRuntime": {"variant": "upstream", "reason": "needsD3D12"}}"#).pendingRuntime)
        XCTAssertNil(load(#"{"pendingRuntime": "arm64"}"#).pendingRuntime)
        XCTAssertEqual(load(#"{"requirement": "yes", "variant": "arm64"}"#).requirement, RuntimeRequirement.none)
        XCTAssertEqual(load(#"{"requirement": "d3dMetal"}"#).requirement, .d3dMetal)
        XCTAssertNil(load(#"{"requirement": "d3dMetal"}"#).usesD3DMetal)
        XCTAssertNil(load(#"{"usesD3DMetal": "yes"}"#).usesD3DMetal)
        XCTAssertNil(load(#"{"launchOptionsVariant": "upstream"}"#).launchOptionsVariant)
    }

    func testUpdateChangesOnlyTheLaunchersFieldsOnTheFileAsItIsNow() {
        let ops = testOps(stderr: { _ in })
        var onDisk = GameState()
        onDisk.variant = .arm64
        onDisk.useLowerDirectX = true
        onDisk.dismissedSuggestions = [.variant(.cx)]
        try! onDisk.save(appSupport: tmp, appId: "7670", ops: ops)
        XCTAssertTrue(GameState.update(appSupport: tmp, appId: "7670", ops: ops) {
            $0.requirement = .d3dMetal
            $0.usesD3DMetal = true
            $0.launchOptionsVariant = .cx
            $0.pendingSuggestion = .lowerDirectX(.d3d9)
            $0.pendingRuntime = RuntimeRequest(variant: .cx, reason: .needsD3DMetal)
            $0.variant = .cx
            $0.useLowerDirectX = false
            $0.dismissedSuggestions = []
        })
        var expected = onDisk
        expected.requirement = .d3dMetal
        expected.usesD3DMetal = true
        expected.launchOptionsVariant = .cx
        expected.pendingSuggestion = .lowerDirectX(.d3d9)
        expected.pendingRuntime = RuntimeRequest(variant: .cx, reason: .needsD3DMetal)
        XCTAssertEqual(saved, expected, "the app's fields are never the launcher's to write")
    }

    func testUpdateSavesNothingWhenNothingChangesAndNothingForANonGame() {
        let ops = testOps(dryRun: true, stderr: { _ in })
        XCTAssertTrue(GameState.update(appSupport: tmp, appId: "7670", ops: ops) { $0.variant = .arm64 })
        XCTAssertFalse(GameState.update(appSupport: tmp, appId: "tool", ops: ops) { $0.pendingTips = ["x"] })
        XCTAssertEqual(ops.actions, [])
    }

    func testAnUnknownSuggestionIsDroppedAndTheRestKept() {
        write(FileSystem.join(tmp, "games", "5.json"),
              #"{"pendingSuggestion": "variant:upstream", "dismissedSuggestions": ["variant:cx", "lowerDirectX:8", "x"]}"#)
        let state = GameState.load(appSupport: tmp, appId: "5")
        XCTAssertNil(state.pendingSuggestion)
        XCTAssertEqual(state.dismissedSuggestions, [.variant(.cx)])
    }

    func testTokensRoundTripAndNothingElseParses() {
        for suggestion in [RunSuggestion.lowerDirectX(.d3d11), .lowerDirectX(.d3d9), .variant(.cx), .variant(.arm64)] {
            XCTAssertEqual(RunSuggestion(token: suggestion.token), suggestion)
        }
        for bad in ["", "lowerDirectX", "lowerDirectX:", "lowerDirectX:12", "variant:", "variant:ARM64", "11"] {
            XCTAssertNil(RunSuggestion(token: bad), bad)
        }
    }

    func testChoosingTheLowerPathEndsOnlyAPendingSuggestionOfIt() {
        var state = sample()
        state.chooseLowerDirectX(false)
        XCTAssertFalse(state.useLowerDirectX)
        XCTAssertEqual(state.pendingSuggestion, .variant(.arm64), "another remedy keeps waiting")
        state.pendingSuggestion = .lowerDirectX(.d3d9)
        state.chooseLowerDirectX(true)
        XCTAssertNil(state.pendingSuggestion)
        XCTAssertEqual(state.dismissedSuggestions, [.lowerDirectX(.d3d9), .variant(.cx)])
    }

    func testChoosingARuntimeEndsOnlyAPendingSuggestionOfARuntime() {
        var state = sample()
        state.pendingSuggestion = .lowerDirectX(.d3d9)
        state.chooseVariant(.cx)
        XCTAssertEqual(state.variant, .cx)
        XCTAssertEqual(state.pendingSuggestion, .lowerDirectX(.d3d9))
        state.pendingSuggestion = .variant(.arm64)
        state.chooseVariant(nil)
        XCTAssertNil(state.variant)
        XCTAssertNil(state.pendingSuggestion)
    }

    func testDismissingWithdrawsTheSuggestionForGood() {
        var state = sample()
        state.dismissedSuggestions = []
        state.dismiss(.variant(.arm64))
        XCTAssertNil(state.pendingSuggestion)
        XCTAssertEqual(state.dismissedSuggestions, [.variant(.arm64)])
        XCTAssertEqual(state.directX, [.d3d9, .d3d10])
    }
}
