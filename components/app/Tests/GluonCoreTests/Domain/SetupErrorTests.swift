import XCTest
@testable import GluonCore

final class SetupErrorTests: XCTestCase {
    func testWrappingKeepsASetupErrorAsIs() {
        let original = SetupError("codesign failed")
        XCTAssertEqual(SetupError(wrapping: original), original)
        XCTAssertFalse(original.isPermissionDenied)
    }

    func testPermissionFailuresAreRecognised() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        XCTAssertTrue(SetupError(wrapping: posix).isPermissionDenied)

        let cocoa = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        XCTAssertTrue(SetupError(wrapping: cocoa).isPermissionDenied)
    }

    func testPermissionFailureInTheUnderlyingErrorCounts() {
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let outer = NSError(domain: "Other", code: 1, userInfo: [NSUnderlyingErrorKey: underlying])
        XCTAssertTrue(SetupError(wrapping: outer).isPermissionDenied)
    }

    func testOtherErrorsKeepTheirDescription() {
        let other = NSError(domain: "Other", code: 7, userInfo: [NSLocalizedDescriptionKey: "boom"])
        let wrapped = SetupError(wrapping: other)
        XCTAssertEqual(wrapped.message, "boom")
        XCTAssertFalse(wrapped.isPermissionDenied)
    }
}
