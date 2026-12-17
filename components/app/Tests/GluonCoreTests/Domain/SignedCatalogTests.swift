import XCTest
@testable import GluonCore

/// The trust rules of the runtime catalog: its Ed25519 signature over the exact bytes, and rollback protection.
final class SignedCatalogTests: XCTestCase {
    private let signer = TestCatalogKey()

    func testAValidSignatureGivesTheCatalog() throws {
        let catalog = try signer.signed(sequence: 42).verified(by: signer.publicKey, notBelow: nil)
        XCTAssertEqual(catalog.sequence, 42)
        XCTAssertNotNil(catalog.release(for: .cx))
    }

    func testAnotherKeysSignatureIsRefused() throws {
        let other = TestCatalogKey()
        XCTAssertThrowsError(try other.signed(sequence: 1).verified(by: signer.publicKey, notBelow: nil)) { error in
            XCTAssertEqual(error as? CatalogFailure, .badSignature)
        }
    }

    func testATamperedByteIsRefused() throws {
        var signed = try signer.signed(sequence: 1)
        let index = try XCTUnwrap(signed.catalog.firstIndex(of: UInt8(ascii: "1")))
        signed.catalog[index] = UInt8(ascii: "9")
        XCTAssertThrowsError(try signed.verified(by: signer.publicKey, notBelow: nil)) { error in
            XCTAssertEqual(error as? CatalogFailure, .badSignature)
        }
    }

    func testASignatureThatIsNotBase64OrEmptyIsRefused() throws {
        for signature in ["not base64!", "", "AAAA"] {
            let signed = SignedCatalog(catalog: TestCatalogKey.catalogJSON(sequence: 1), signature: Data(signature.utf8))
            XCTAssertThrowsError(try signed.verified(by: signer.publicKey, notBelow: nil), signature) { error in
                XCTAssertEqual(error as? CatalogFailure, .badSignature)
            }
        }
    }

    func testASignedCatalogThatIsNotACatalogIsRefused() throws {
        let signed = try signer.sign(Data(#"{"format":1,"runtimes":{}}"#.utf8))
        XCTAssertThrowsError(try signed.verified(by: signer.publicKey, notBelow: nil)) { error in
            guard case .malformed? = error as? CatalogFailure else { return XCTFail("\(error)") }
        }
    }

    func testALowerSequenceIsARollbackAndAnEqualOneIsAccepted() throws {
        XCTAssertThrowsError(try signer.signed(sequence: 9).verified(by: signer.publicKey, notBelow: 10)) { error in
            XCTAssertEqual(error as? CatalogFailure, .rollback(sequence: 9, highest: 10))
        }
        XCTAssertEqual(try signer.signed(sequence: 10).verified(by: signer.publicKey, notBelow: 10).sequence, 10)
        XCTAssertEqual(try signer.signed(sequence: 11).verified(by: signer.publicKey, notBelow: 10).sequence, 11)
    }

    func testAKeyMustBeBase64OfA32ByteEd25519Key() {
        for key in ["", "not base64", Data(repeating: 1, count: 31).base64EncodedString()] {
            XCTAssertThrowsError(try CatalogPublicKey(base64: key), key) { error in
                XCTAssertEqual(error as? CatalogFailure, .badKey)
            }
        }
        XCTAssertNoThrow(try CatalogPublicKey(base64: " " + signer.publicKeyBase64 + "\n"))
    }
}
