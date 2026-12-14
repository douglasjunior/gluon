import XCTest
@testable import GluonKit

final class RuntimeLockTests: XCTestCase {
    var tmp = ""
    var runtime = ""
    override func setUp() {
        tmp = makeTemp()
        runtime = FileSystem.join(tmp, "runtimes/cx")
        mkdir(runtime)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testGamesShareTheLock() throws {
        let first = try RuntimeLock(runtime: runtime, mode: .shared)
        let second = try RuntimeLock(runtime: runtime, mode: .shared)
        withExtendedLifetime((first, second)) {}
        XCTAssertTrue(FileSystem.isFile(FileSystem.join(runtime, RuntimeLock.fileName)))
    }

    func testARunningGameRefusesAnUpdateUntilItEnds() throws {
        var game: RuntimeLock? = try RuntimeLock(runtime: runtime, mode: .shared)
        XCTAssertThrowsError(try RuntimeLock(runtime: runtime, mode: .exclusive)) { error in
            XCTAssertEqual(error as? RuntimeLock.Failure, .busy(runtime))
        }
        withExtendedLifetime(game) {}
        game = nil
        XCTAssertNoThrow(try RuntimeLock(runtime: runtime, mode: .exclusive))
    }

    func testAnUpdateRefusesAGame() throws {
        let update = try RuntimeLock(runtime: runtime, mode: .exclusive)
        XCTAssertThrowsError(try RuntimeLock(runtime: runtime, mode: .shared)) { error in
            XCTAssertEqual(error as? RuntimeLock.Failure, .busy(runtime))
        }
        XCTAssertThrowsError(try RuntimeLock(runtime: runtime, mode: .exclusive))
        withExtendedLifetime(update) {}
    }

    func testAMissingRuntimeCannotBeLocked() {
        let missing = FileSystem.join(tmp, "runtimes/arm64")
        XCTAssertThrowsError(try RuntimeLock(runtime: missing, mode: .shared)) { error in
            XCTAssertEqual(error as? RuntimeLock.Failure,
                           .unavailable(path: FileSystem.join(missing, RuntimeLock.fileName), code: ENOENT))
        }
    }

    func testALockOnAReplacedFolderDoesNotHoldTheNewOne() throws {
        let old = try RuntimeLock(runtime: runtime, mode: .shared)
        try FileManager.default.moveItem(atPath: runtime, toPath: runtime + ".old")
        mkdir(runtime)
        XCTAssertNoThrow(try RuntimeLock(runtime: runtime, mode: .exclusive))
        withExtendedLifetime(old) {}
    }
}
