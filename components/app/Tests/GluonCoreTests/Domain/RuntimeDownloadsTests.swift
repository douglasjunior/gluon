import XCTest
import GluonKit
@testable import GluonCore

final class RuntimeDownloadsTests: XCTestCase {
    private let phase = RuntimeInstallPhase.downloading(received: 1, total: 2)

    func testAClaimHoldsTheRuntimeUntilItEndsAndASecondRequestJoins() {
        var downloads = RuntimeDownloads()
        XCTAssertTrue(downloads.claim(.arm64))
        XCTAssertEqual(downloads[.arm64], .preparing)
        XCTAssertTrue(downloads.isBusy(.arm64))
        XCTAssertFalse(downloads.claim(.arm64), "a second request joins the running one")
        XCTAssertTrue(downloads.claim(.cx), "each runtime downloads on its own")
        downloads.advance(.arm64, to: phase)
        XCTAssertEqual(downloads[.arm64], .running(phase))
        XCTAssertFalse(downloads.claim(.arm64))
    }

    func testAnInstallOrACancellationLeavesNothingAndAFailureStaysUntilTheNextClaim() {
        var downloads = RuntimeDownloads()
        for outcome in [RuntimeDownloads.Outcome.installed, .cancelled] {
            XCTAssertTrue(downloads.claim(.cx))
            downloads.finish(.cx, outcome)
            XCTAssertNil(downloads[.cx], "\(outcome)")
        }
        XCTAssertTrue(downloads.claim(.cx))
        downloads.finish(.cx, .failed(.checksumMismatch))
        XCTAssertEqual(downloads[.cx], .failed(.checksumMismatch))
        XCTAssertFalse(downloads.isBusy(.cx))
        XCTAssertTrue(downloads.claim(.cx), "Try again")
        XCTAssertEqual(downloads[.cx], .preparing)
    }

    func testProgressAfterTheEndIsIgnored() {
        var downloads = RuntimeDownloads()
        downloads.advance(.cx, to: phase)
        XCTAssertNil(downloads[.cx])
        XCTAssertTrue(downloads.claim(.cx))
        downloads.finish(.cx, .failed(.network("offline")))
        downloads.advance(.cx, to: phase)
        XCTAssertEqual(downloads[.cx], .failed(.network("offline")))
    }

    func testARefusalShowsWithoutTakingARunningDownload() {
        var downloads = RuntimeDownloads()
        downloads.refuse(.cx, .inUse(.cx))
        XCTAssertEqual(downloads[.cx], .failed(.inUse(.cx)))
        XCTAssertTrue(downloads.claim(.cx))
        downloads.refuse(.cx, .catalogUnavailable)
        XCTAssertEqual(downloads[.cx], .preparing, "a running download is not replaced")
    }
}
