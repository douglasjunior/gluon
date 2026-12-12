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
        return state
    }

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
}
