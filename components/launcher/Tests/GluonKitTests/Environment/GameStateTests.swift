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
        state.suggestionPending = true
        state.suggestionDismissed = true
        state.variant = .arm64
        state.pendingRuntime = .arm64
        return state
    }

    /// A game executable whose bytes name the given DLLs.
    private func makeExe(_ dlls: [String], mtime: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> String {
        let path = FileSystem.join(tmp, "game", "Game.exe")
        write(path, "MZ\0PE\0\0" + dlls.map { $0 + ".dll\0" }.joined(), mtime: mtime)
        return path
    }

    private func refresh(_ exe: String, appId: String = "7670", ops: Ops = Ops(stderr: { _ in })) -> GameState? {
        GameState.refreshed(appSupport: tmp, appId: appId, program: exe, ops: ops)
    }

    private var saved: GameState { GameState.load(appSupport: tmp, appId: "7670") }

    func testSaveAndLoadRoundTrip() throws {
        let state = sample()
        try state.save(appSupport: tmp, appId: "7670", ops: Ops(stderr: { _ in }))
        XCTAssertTrue(FileSystem.isFile(FileSystem.join(tmp, "games", "7670.json")))
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), state)
    }

    func testDryRunReportsTheWriteAndSavesNothing() throws {
        let ops = Ops(dryRun: true, stderr: { _ in })
        try sample().save(appSupport: tmp, appId: "7670", ops: ops)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "games")))
        XCTAssertTrue(ops.actions.contains("write " + FileSystem.join(tmp, "games", "7670.json")))
    }

    func testMissingDamagedAndWronglyTypedFilesGiveDefaults() {
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), GameState())
        write(FileSystem.join(tmp, "games", "7670.json"), "{")
        XCTAssertEqual(GameState.load(appSupport: tmp, appId: "7670"), GameState())
        write(FileSystem.join(tmp, "games", "7670.json"),
              #"{"directX": "9", "useLowerDirectX": "yes", "suggestionPending": 1, "exe": 5, "extra": true}"#)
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
            try sample().save(appSupport: tmp, appId: bad, ops: Ops(stderr: { _ in }))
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
        try chosen.save(appSupport: tmp, appId: "7670", ops: Ops(stderr: { _ in }))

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
        let ops = Ops(dryRun: true, stderr: { _ in })
        XCTAssertEqual(refresh(makeExe(["d3d9", "d3d10"]), ops: ops)?.directX, [.d3d9, .d3d10])
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "games")))
        XCTAssertTrue(ops.actions.contains { $0.hasPrefix("write ") && $0.hasSuffix("games/7670.json") })
    }

    func testAnswersChangeOnlyTheirOwnFlags() {
        var state = sample()
        state.chooseLowerDirectX(false)
        XCTAssertFalse(state.useLowerDirectX)
        XCTAssertFalse(state.suggestionPending)
        XCTAssertTrue(state.suggestionDismissed)
        state.suggestionPending = true
        state.suggestionDismissed = false
        state.dismissOffer()
        XCTAssertFalse(state.suggestionPending)
        XCTAssertTrue(state.suggestionDismissed)
        XCTAssertEqual(state.directX, [.d3d9, .d3d10])
    }
}
