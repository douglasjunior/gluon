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
        XCTAssertEqual(FileSystem.join("", "bin", "x"), "bin/x")
        XCTAssertEqual(FileSystem.join("a/", "b"), "a/b")
        XCTAssertEqual(FileSystem.join("a", "/b"), "/b")
        XCTAssertEqual(FileSystem.normpath("/a/./b/../c//d"), "/a/c/d")
        XCTAssertEqual(FileSystem.normpath("../a"), "../a")
        XCTAssertEqual(FileSystem.relpath("/p/AppData/Roaming", start: "/p"), "AppData/Roaming")
        XCTAssertEqual(FileSystem.relpath("/p/Documents", start: "/p/Local Settings"), "../Documents")
    }

    func testRealpathResolvesSymlinksAndMissingTails() {
        mkdir(FileSystem.join(tmp, "real"))
        link("real", FileSystem.join(tmp, "l"))
        XCTAssertEqual(FileSystem.realpath(FileSystem.join(tmp, "l/missing/x")), FileSystem.join(tmp, "real/missing/x"))
        XCTAssertEqual(FileSystem.realpath(FileSystem.join(tmp, "l/../real")), FileSystem.join(tmp, "real"))
    }

    func testByteSearchAndRstrip() {
        XCTAssertTrue(Array("a SteamClientDll64 b".utf8).containsUTF8("SteamClientDll64"))
        XCTAssertFalse(Array("Steam".utf8).containsUTF8("SteamClientDll64"))
        XCTAssertTrue(Array<UInt8>().containsUTF8(""))
        XCTAssertEqual("/a//".rstrip("/"), "/a")
    }

    func testJSONQuoteIsAscii() {
        XCTAssertEqual(JSONText.quote("a\"b\\c\n"), #""a\"b\\c\n""#)
        XCTAssertEqual(JSONText.quote("\u{E9}"), "\"\\u00e9\"")
    }
}
