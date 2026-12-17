import XCTest
@testable import GluonKit

final class RuntimeMarkerTests: XCTestCase {
    private var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func testAFolderWithoutAKnownVariantIsNoRuntime() {
        write(FileSystem.join(tmp, "odd/share/gluon/variant"), "upstream\n")
        write(FileSystem.join(tmp, "odd/share/gluon/runtime-hash"), "abc\n")
        XCTAssertNil(RuntimeMarker.read(at: FileSystem.join(tmp, "odd")))
        XCTAssertNil(RuntimeMarker.read(at: FileSystem.join(tmp, "none")))
    }

    func testTheVariantAndTheHashAreTrimmed() {
        let root = FileSystem.join(tmp, "rt")
        write(FileSystem.join(root, "share/gluon/variant"), "arm64\n")
        XCTAssertEqual(RuntimeMarker.read(at: root), RuntimeMarker(variant: .arm64, hash: nil))
        write(FileSystem.join(root, "share/gluon/runtime-hash"), "  abc123\n")
        XCTAssertEqual(RuntimeMarker.read(at: root), RuntimeMarker(variant: .arm64, hash: "abc123"))
        write(FileSystem.join(root, "share/gluon/runtime-hash"), "\n")
        XCTAssertEqual(RuntimeMarker.read(at: root), RuntimeMarker(variant: .arm64, hash: nil))
    }
}
