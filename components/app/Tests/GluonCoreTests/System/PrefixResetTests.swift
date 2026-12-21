import XCTest
@testable import GluonCore

final class PrefixResetTests: XCTestCase {
    private var compat: URL!

    override func setUpWithError() throws {
        compat = FileManager.default.temporaryDirectory.appendingPathComponent("gluon-reset-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: compat, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: compat) }

    private func make(_ names: String...) throws {
        for name in names {
            try FileManager.default.createDirectory(at: compat.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
    }

    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }

    func testTheActivePrefixAndEveryParkedOneGoAndTheParkedOnesFirst() throws {
        try make("pfx", "pfx.cx", "pfx.arm64", "pfx.new", "version", "gstreamer-1.0", "pfxother", "pfx.backup",
                "pfx.cx.old")
        var moved: [URL] = []
        let reset = PrefixReset { moved.append($0) }
        let result = try reset.reset(compatData: compat)
        XCTAssertEqual(names(result), ["pfx.arm64", "pfx.cx", "pfx.new", "pfx"])
        XCTAssertEqual(moved, result)
        XCTAssertTrue(FileManager.default.fileExists(atPath: compat.appendingPathComponent("pfx.backup").path),
                      "a pfx.* that is no slot is the user's")
    }

    func testNothingElseInTheDataFolderIsTouched() throws {
        try make("pfx", "config_info", "version")
        let reset = PrefixReset { try FileManager.default.removeItem(at: $0) }
        try reset.reset(compatData: compat)
        let left = try FileManager.default.contentsOfDirectory(atPath: compat.path).sorted()
        XCTAssertEqual(left, ["config_info", "version"])
    }

    func testAFailureLeavesTheActivePrefixWhole() throws {
        try make("pfx", "pfx.cx")
        struct Refused: Error {}
        let reset = PrefixReset { _ in throw Refused() }
        XCTAssertThrowsError(try reset.reset(compatData: compat))
        XCTAssertTrue(FileManager.default.fileExists(atPath: compat.appendingPathComponent("pfx").path))
    }

    func testAFolderWithNoPrefixResetsNothing() throws {
        XCTAssertEqual(try PrefixReset { _ in XCTFail("nothing to move") }.reset(compatData: compat), [])
    }
}
