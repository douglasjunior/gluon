import XCTest
@testable import GluonKit

final class PathTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testPathHelpers() {
        XCTAssertEqual(FileSystem.dirname("a/b/c.exe"), "a/b")
        XCTAssertEqual(FileSystem.dirname("c.exe"), "")
        XCTAssertEqual(FileSystem.dirname("/c.exe"), "/")
        XCTAssertEqual(FileSystem.basename("a/b/"), "")
        XCTAssertEqual(FileSystem.windowsPath(of: "/Users/u/Library/Steam"), #"Z:\Users\u\Library\Steam"#)
        XCTAssertEqual(FileSystem.join("", "bin", "x"), "bin/x")
        XCTAssertEqual(FileSystem.join("a/", "b"), "a/b")
        XCTAssertEqual(FileSystem.join("a", "/b"), "/b")
        XCTAssertEqual(FileSystem.normalized("/a/./b/../c//d"), "/a/c/d")
        XCTAssertEqual(FileSystem.normalized("../a"), "../a")
        XCTAssertEqual(FileSystem.relativePath("/p/AppData/Roaming", from: "/p"), "AppData/Roaming")
        XCTAssertEqual(FileSystem.relativePath("/p/Documents", from: "/p/Local Settings"), "../Documents")
    }

    func testRealpathResolvesSymlinksAndMissingTails() {
        mkdir(FileSystem.join(tmp, "real"))
        link("real", FileSystem.join(tmp, "l"))
        XCTAssertEqual(FileSystem.realpath(FileSystem.join(tmp, "l/missing/x")), FileSystem.join(tmp, "real/missing/x"))
        XCTAssertEqual(FileSystem.realpath(FileSystem.join(tmp, "l/../real")), FileSystem.join(tmp, "real"))
    }

    func testByteSearchAndTrailingTrim() {
        XCTAssertTrue(Array("a SteamClientDll64 b".utf8).containsUTF8("SteamClientDll64"))
        XCTAssertFalse(Array("Steam".utf8).containsUTF8("SteamClientDll64"))
        XCTAssertTrue(Array<UInt8>().containsUTF8(""))
        XCTAssertEqual("/a//".removingTrailing("/"), "/a")
    }
}
