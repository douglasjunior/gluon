import XCTest
@testable import GluonCore

@MainActor
final class DirectoryWatcherTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUp() {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("gluon-watch-" + UUID().uuidString).appendingPathComponent("games")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    func testAnAtomicallyReplacedFileIsSeenAndAMissingFolderIsCreated() throws {
        let changed = expectation(description: "the watcher saw the write")
        changed.assertForOverFulfill = false
        let watcher = DirectoryWatcher(directory: folder) { changed.fulfill() }
        XCTAssertNotNil(watcher)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "created so there is something to watch")
        try Data("{}".utf8).write(to: folder.appendingPathComponent("7.json"), options: .atomic)
        wait(for: [changed], timeout: 5)
        withExtendedLifetime(watcher) {}
    }

    func testAReleasedWatcherStaysQuiet() throws {
        let changed = expectation(description: "no call after release")
        changed.isInverted = true
        var watcher = DirectoryWatcher(directory: folder) { changed.fulfill() }
        XCTAssertNotNil(watcher)
        watcher = nil
        try Data("{}".utf8).write(to: folder.appendingPathComponent("7.json"), options: .atomic)
        wait(for: [changed], timeout: 1)
    }
}
