import XCTest
@testable import GluonKit

final class WineCommandTests: XCTestCase {
    func testRosettaWrapsWineInArchAndReappliesDyld() {
        let env = ["DYLD_FALLBACK_LIBRARY_PATH": "/l:", "OTHER": "x"]
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: env, translation: .rosetta),
                       ["/usr/bin/arch", "-x86_64", "/usr/bin/env", "DYLD_FALLBACK_LIBRARY_PATH=/l:", "/rt/bin/wine"])
    }

    func testFexRunsTheNativeWineDirectly() {
        XCTAssertEqual(WineCommand.wine(root: "/rt", env: ["DYLD_FALLBACK_LIBRARY_PATH": "/l:"], translation: .fex),
                       ["/rt/bin/wine"])
    }

    func testEachVariantHasItsTranslation() {
        XCTAssertEqual(WineVariant.cx.translation, .rosetta)
        XCTAssertEqual(WineVariant.arm64.translation, .fex)
        XCTAssertTrue(WineVariant.cx.needsRosetta)
        XCTAssertFalse(WineVariant.arm64.needsRosetta)
    }

    func testBridgedCommandOnlyWhenTheBridgeExists() {
        XCTAssertEqual(WineCommand.bridged(wine: ["w"], bridge: "b.exe", args: ["g.exe", "-x"]),
                       ["w", "b.exe", "g.exe", "-x"])
        XCTAssertEqual(WineCommand.bridged(wine: ["w"], bridge: nil, args: ["g.exe"]), ["w", "g.exe"])
    }
}
