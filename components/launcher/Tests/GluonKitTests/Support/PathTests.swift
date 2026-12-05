import XCTest
@testable import GluonKit

final class PathTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testPathHelpers() {
        XCTAssertEqual(FS.dirname("a/b/c.exe"), "a/b")
        XCTAssertEqual(FS.dirname("c.exe"), "")
        XCTAssertEqual(FS.dirname("/c.exe"), "/")
        XCTAssertEqual(FS.basename("a/b/"), "")
        XCTAssertEqual(FS.join("", "bin", "x"), "bin/x")
        XCTAssertEqual(FS.join("a/", "b"), "a/b")
        XCTAssertEqual(FS.join("a", "/b"), "/b")
        XCTAssertEqual(FS.normpath("/a/./b/../c//d"), "/a/c/d")
        XCTAssertEqual(FS.normpath("../a"), "../a")
        XCTAssertEqual(FS.relpath("/p/AppData/Roaming", start: "/p"), "AppData/Roaming")
        XCTAssertEqual(FS.relpath("/p/Documents", start: "/p/Local Settings"), "../Documents")
    }

    func testRealpathResolvesSymlinksAndMissingTails() {
        mkdir(FS.join(tmp, "real"))
        link("real", FS.join(tmp, "l"))
        XCTAssertEqual(FS.realpath(FS.join(tmp, "l/missing/x")), FS.join(tmp, "real/missing/x"))
        XCTAssertEqual(FS.realpath(FS.join(tmp, "l/../real")), FS.join(tmp, "real"))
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
