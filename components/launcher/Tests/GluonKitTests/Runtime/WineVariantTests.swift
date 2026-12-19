import XCTest
@testable import GluonKit

final class WineVariantTests: XCTestCase {
    private func version(_ major: Int, _ minor: Int = 0, _ patch: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    func testEachVariantNeedsItsMinimumMacOSOrLater() {
        XCTAssertEqual(WineVariant.cx.minimumMacOS.majorVersion, 15)
        XCTAssertEqual(WineVariant.arm64.minimumMacOS.majorVersion, 26)
        XCTAssertTrue(WineVariant.cx.isSupported(on: version(15)))
        XCTAssertFalse(WineVariant.cx.isSupported(on: version(14, 7, 6)))
        XCTAssertFalse(WineVariant.arm64.isSupported(on: version(15, 6, 1)))
        XCTAssertTrue(WineVariant.arm64.isSupported(on: version(26)))
        XCTAssertTrue(WineVariant.arm64.isSupported(on: version(27, 2)))
    }

    func testTheFallbackRunsEverywhereGluonDoes() {
        XCTAssertTrue(WineVariant.fallback.isSupported(on: version(15)))
    }

    func testOnlyTheVariantsWithADirect3D12BackendRunAGameThatNeedsIt() {
        XCTAssertTrue(WineVariant.cx.supportsD3D12)
        XCTAssertFalse(WineVariant.arm64.supportsD3D12)
        XCTAssertTrue(WineVariant.cx.runs(requiring: .direct3D12, on: version(15)))
        XCTAssertFalse(WineVariant.arm64.runs(requiring: .direct3D12, on: version(26)))
        XCTAssertTrue(WineVariant.arm64.runs(requiring: .none, on: version(26)))
        XCTAssertFalse(WineVariant.arm64.runs(requiring: .none, on: version(15)), "the macOS still decides")
        XCTAssertFalse(WineVariant.cx.runs(requiring: .direct3D12, on: version(14)))
    }

    func testTheReplacementIsTheFirstRuntimeThatRunsTheRequirementOnThisMacOS() {
        for variant in WineVariant.allCases where !variant.satisfies(.direct3D12) {
            XCTAssertEqual(variant.replacement(for: .direct3D12, on: version(26)), .cx)
            XCTAssertEqual(variant.replacement(for: .d3dMetal, on: version(15)), .cx)
            XCTAssertNil(variant.replacement(for: .direct3D12, on: version(14)), "no runtime runs it here")
        }
    }

    func testARuntimeThatGivesTheRequirementHasNoReplacement() {
        XCTAssertNil(WineVariant.cx.replacement(for: .direct3D12, on: version(26)))
        for variant in WineVariant.allCases {
            XCTAssertNil(variant.replacement(for: .none, on: version(26)))
        }
    }

    func testEachRequirementIsAnsweredByItsOwnProperty() {
        for variant in WineVariant.allCases {
            XCTAssertTrue(variant.satisfies(.none))
            XCTAssertEqual(variant.satisfies(.direct3D12), variant.supportsD3D12, "\(variant)")
            XCTAssertEqual(variant.satisfies(.d3dMetal), variant.supportsD3DMetal, "\(variant)")
        }
        XCTAssertTrue(WineVariant.cx.runs(requiring: .d3dMetal, on: version(15)))
        XCTAssertFalse(WineVariant.arm64.runs(requiring: .d3dMetal, on: version(26)))
    }

    func testAVersionIsWrittenWithoutTrailingZeros() {
        XCTAssertEqual(version(26).shortText, "26")
        XCTAssertEqual(version(15, 4).shortText, "15.4")
        XCTAssertEqual(version(15, 0, 2).shortText, "15.0.2")
        XCTAssertEqual(version(15, 4, 1).shortText, "15.4.1")
    }
}
