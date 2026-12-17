import XCTest
import GluonKit
@testable import GluonCore

final class RuntimeDownloadGateTests: XCTestCase {
    private func catalog(runtimeFormat: Int = RuntimeMarker.format) -> RuntimeCatalog {
        RuntimeCatalog(sequence: 1, releases: [.cx: RuntimeRelease(
            hash: String(repeating: "a", count: 64), url: URL(string: "https://example.invalid/r.tar.xz")!,
            sha256: String(repeating: "b", count: 64), size: 10, runtimeFormat: runtimeFormat)])
    }

    private func gate(_ catalog: RuntimeCatalog?, variant: WineVariant = .cx,
                      canVerify: Bool = true) -> RuntimeInstallFailure? {
        guard case .failure(let failure) = RuntimeDownloadGate.release(of: variant, in: catalog,
                                                                       canVerifySignatures: canVerify) else {
            return nil
        }
        return failure
    }

    func testAListedReleaseOfThisFormatCanBeDownloaded() throws {
        let release = try RuntimeDownloadGate.release(of: .cx, in: catalog(), canVerifySignatures: true).get()
        XCTAssertEqual(release.size, 10)
    }

    func testWithoutACatalogOrAnEntryThereIsNothingToDownload() {
        XCTAssertEqual(gate(nil), .catalogUnavailable)
        XCTAssertEqual(gate(catalog(), variant: .arm64), .catalogUnavailable)
    }

    func testARuntimeOfAnotherFormatIsRefused() {
        XCTAssertEqual(gate(catalog(runtimeFormat: RuntimeMarker.format + 1)), .needsNewerGluon)
        XCTAssertEqual(gate(catalog(runtimeFormat: RuntimeMarker.format - 1)), .runtimeTooOld)
        XCTAssertEqual(gate(catalog(runtimeFormat: RuntimeMarker.format + 1), canVerify: false), .needsNewerGluon,
                       "the format is told first: updating Gluon is the remedy either way")
    }

    func testACopyThatCannotCheckSignaturesDownloadsNothing() {
        XCTAssertEqual(gate(catalog(), canVerify: false), .developmentCopy)
    }
}
