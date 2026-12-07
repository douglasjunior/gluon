import Foundation
import XCTest
@testable import GluonCore

final class LossyUTF8Tests: XCTestCase {
    func testDecodesValidAndInvalidUTF8Sequences() {
        XCTAssertEqual(LossyUTF8.decode(Data()), "")
        XCTAssertEqual(LossyUTF8.decode(Data("hello 🌍".utf8)), "hello 🌍")

        let invalid = Data([0x6F, 0x6B, 0xFF, 0xFE, 0x21]) // "ok\xFF\xFE!"
        XCTAssertEqual(LossyUTF8.decode(invalid), "ok\u{FFFD}\u{FFFD}!")

        // Truncated 3-byte UTF-8 sequence followed by ASCII.
        let truncated = Data([0xE2, 0x82, 0x41])
        XCTAssertEqual(LossyUTF8.decode(truncated), "\u{FFFD}A")
    }
}
