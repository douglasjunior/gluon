import XCTest
@testable import GluonCore

final class VDFTests: XCTestCase {
    func testParsesNestedBlocksAndStrings() {
        let root = VDF.parse("""
        "Outer" { "key" "value" "Inner" { "deep" "1" } }
        """)
        guard case .dict(let outer)? = root["Outer"] else { return XCTFail("Outer is not a block") }
        XCTAssertEqual(VDF.string("key", outer), "value")
        guard case .dict(let inner)? = outer["Inner"] else { return XCTFail("Inner is not a block") }
        XCTAssertEqual(VDF.string("deep", inner), "1")
        XCTAssertNil(VDF.string("missing", inner))
    }

    func testEscapesInsideStrings() {
        let root = VDF.parse(#""path" "C:\\games\\x" "text" "a\nb" "quote" "say \"hi\"""#)
        XCTAssertEqual(VDF.string("path", root), #"C:\games\x"#)
        XCTAssertEqual(VDF.string("text", root), "a\nb")
        XCTAssertEqual(VDF.string("quote", root), #"say "hi""#)
    }

    func testFindIsCaseInsensitiveAndDepthFirst() {
        let root = VDF.parse(#""a" { "b" { "CompatToolMapping" { "0" { "name" "x" } } } }"#)
        let found = VDF.find("comPATtoolmapping", in: root)
        XCTAssertNotNil(found)
        XCTAssertNil(VDF.find("nothing", in: root))
    }

    func testTruncatedInputKeepsWhatWasParsed() {
        let root = VDF.parse(#""a" "1" "b""#)
        XCTAssertEqual(VDF.string("a", root), "1")
        XCTAssertNil(VDF.string("b", root))
    }
}
