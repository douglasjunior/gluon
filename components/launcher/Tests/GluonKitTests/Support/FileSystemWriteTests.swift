import XCTest
@testable import GluonKit

final class FileSystemWriteTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func contents(_ path: String) -> String { String(decoding: FileSystem.readBytes(path) ?? [], as: UTF8.self) }

    func testAtomicWriteReplacesTheFileInsteadOfRewritingItsInode() throws {
        let path = FileSystem.join(tmp, "state.json")
        let alias = FileSystem.join(tmp, "alias.json")
        write(path, "old")
        XCTAssertEqual(link(path, alias: alias), 0)
        try FileSystem.writeText("new", to: path)
        XCTAssertEqual(contents(path), "new")
        XCTAssertEqual(contents(alias), "old", "a rewrite in place would show through the other name")
        XCTAssertEqual(try FileSystem.directoryEntries(tmp).sorted(), ["alias.json", "state.json"])
    }

    private func link(_ path: String, alias: String) -> Int32 { Darwin.link(path, alias) }
}
