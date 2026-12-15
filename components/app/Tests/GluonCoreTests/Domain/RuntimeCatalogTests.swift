import XCTest
import GluonKit
@testable import GluonCore

final class RuntimeCatalogTests: XCTestCase {
    private let hashA = String(repeating: "a", count: 64)
    private let hashB = String(repeating: "b", count: 64)

    private func json(format: Int = 2, sequence: Int64 = 7, runtimes: String) -> Data {
        Data(#"{"format":\#(format),"sequence":\#(sequence),"runtimes":{\#(runtimes)}}"#.utf8)
    }

    private func entry(_ variant: String, hash: String? = nil, url: String? = nil, sha256: String? = nil,
                       size: Int = 1234, runtimeFormat: Int = RuntimeMarker.format) -> String {
        let hash = hash ?? hashA
        let url = url ?? "https://example.invalid/gluon-runtime-\(variant)-\(hash).tar.xz"
        return #""\#(variant)":{"hash":"\#(hash)","url":"\#(url)","sha256":"\#(sha256 ?? hashB)","size":\#(size),"#
            + #""runtimeFormat":\#(runtimeFormat)}"#
    }

    func testDecodesEveryKnownVariant() throws {
        let catalog = try RuntimeCatalog.decode(json(runtimes: entry("cx") + "," + entry("arm64", hash: hashB)))
        XCTAssertEqual(Set(catalog.releases.keys), [.cx, .arm64])
        XCTAssertEqual(catalog.sequence, 7)
        let cx = try XCTUnwrap(catalog.release(for: .cx))
        XCTAssertEqual(cx.runtimeFormat, RuntimeMarker.format)
        XCTAssertEqual(cx.hash, hashA)
        XCTAssertEqual(cx.sha256, hashB)
        XCTAssertEqual(cx.size, 1234)
        XCTAssertEqual(cx.url.absoluteString, "https://example.invalid/gluon-runtime-cx-\(hashA).tar.xz")
        XCTAssertEqual(catalog.release(for: .arm64)?.hash, hashB)
    }

    func testSkipsVariantsThisBuildDoesNotKnow() throws {
        let catalog = try RuntimeCatalog.decode(json(runtimes: entry("cx") + "," + entry("riscv")))
        XCTAssertEqual(Array(catalog.releases.keys), [.cx])
    }

    func testRefusesAnotherFormatABadSequenceAndBrokenJSON() {
        XCTAssertThrowsError(try RuntimeCatalog.decode(json(format: 1, runtimes: entry("cx")))) { error in
            XCTAssertEqual(error as? CatalogFailure, .malformed("format 1; this Gluon reads format 2"))
        }
        XCTAssertThrowsError(try RuntimeCatalog.decode(json(sequence: 0, runtimes: entry("cx"))))
        XCTAssertThrowsError(try RuntimeCatalog.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try RuntimeCatalog.decode(Data(#"{"format":2,"sequence":1}"#.utf8)))
        XCTAssertThrowsError(try RuntimeCatalog.decode(Data(#"{"format":2,"runtimes":{}}"#.utf8)), "no sequence")
    }

    func testRefusesMalformedEntries() {
        let bad = [entry("cx", hash: "abc"), entry("cx", sha256: hashA.uppercased()), entry("cx", size: 0),
                   entry("cx", url: "http://example.invalid/r.tar.xz"), entry("cx", url: "not a url"),
                   entry("cx", runtimeFormat: 0)]
        for runtimes in bad {
            XCTAssertThrowsError(try RuntimeCatalog.decode(json(runtimes: runtimes)), runtimes)
        }
    }

    func testOnlyAReleaseOfThisGluonsRuntimeFormatIsInstallable() throws {
        let format = RuntimeMarker.format
        let catalog = try RuntimeCatalog.decode(json(runtimes: entry("cx", runtimeFormat: format + 1) + ","
            + entry("arm64", runtimeFormat: format)))
        XCTAssertNil(catalog.release(for: .cx), "built for a newer Gluon")
        XCTAssertEqual(catalog.formatMatch(for: .cx), .needsNewerGluon)
        XCTAssertNotNil(catalog.release(for: .arm64))
        XCTAssertEqual(catalog.formatMatch(for: .arm64), .compatible)
        let older = try RuntimeCatalog.decode(json(runtimes: entry("cx", runtimeFormat: format - 1)))
        XCTAssertNil(older.release(for: .cx))
        XCTAssertEqual(older.formatMatch(for: .cx), .runtimeTooOld)
        XCTAssertNil(older.formatMatch(for: .arm64), "not listed")
    }

    func testFormatMatchComparesWithTheAppsFormat() {
        XCTAssertEqual(RuntimeFormatMatch.of(runtimeFormat: 5, appFormat: 5), .compatible)
        XCTAssertEqual(RuntimeFormatMatch.of(runtimeFormat: 6, appFormat: 5), .needsNewerGluon)
        XCTAssertEqual(RuntimeFormatMatch.of(runtimeFormat: 4, appFormat: 5), .runtimeTooOld)
        XCTAssertEqual(RuntimeFormatMatch.of(runtimeFormat: RuntimeMarker.format), .compatible, "defaults to this app")
    }

    func testStatusComparesTheInstalledHashWithTheCatalog() {
        let release = RuntimeRelease(hash: hashA, url: URL(string: "https://x.invalid/r")!, sha256: hashB, size: 1)
        func installed(_ hash: String?, linked: Bool = false) -> InstalledRuntime {
            InstalledRuntime(variant: .cx, hash: hash, isLinked: linked)
        }
        XCTAssertEqual(RuntimeStatus.of(nil, release: release), .notInstalled)
        XCTAssertEqual(RuntimeStatus.of(installed(hashA), release: release), .current)
        XCTAssertEqual(RuntimeStatus.of(installed(hashB), release: release), .outdated)
        XCTAssertEqual(RuntimeStatus.of(installed(nil), release: release), .outdated, "a runtime with no hash")
        XCTAssertEqual(RuntimeStatus.of(installed(hashB, linked: true), release: release), .linked,
                       "a development link is never replaced")
        XCTAssertEqual(RuntimeStatus.of(installed(hashB, linked: true), release: nil), .linked)
        XCTAssertEqual(RuntimeStatus.of(installed(hashB), release: nil), .current, "nothing to compare with")
        XCTAssertFalse(RuntimeStatus.notInstalled.isInstalled)
        XCTAssertTrue(RuntimeStatus.outdated.isInstalled)
        XCTAssertTrue(RuntimeStatus.linked.isInstalled)
        XCTAssertEqual([RuntimeStatus.notInstalled, .current, .outdated, .linked].map(\.isUpToDate),
                       [false, true, false, true])
    }

    func testDownloadFractionAndSpaceNeeded() {
        XCTAssertEqual(RuntimeInstallPhase.downloading(received: 25, total: 100).fraction, 0.25)
        XCTAssertEqual(RuntimeInstallPhase.downloading(received: 200, total: 100).fraction, 1)
        XCTAssertNil(RuntimeInstallPhase.unpacking.fraction)
        let release = RuntimeRelease(hash: hashA, url: URL(string: "https://x.invalid/r")!, sha256: hashB,
                                     size: 1_000)
        XCTAssertGreaterThan(release.requiredDiskBytes, release.size)
    }
}
