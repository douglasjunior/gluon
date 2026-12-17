import CryptoKit
import Foundation

/// The Ed25519 public key a runtime catalog's signature is checked with (ADR 0057).
public struct CatalogPublicKey: Sendable {
    /// The key Gluon.app trusts, base64 of the raw 32-byte public key. Its private half signs the catalog in CI
    /// (secret `GLUON_CATALOG_SIGNING_KEY`, scripts/sign-catalog.sh); a new key pair needs a new app release
    /// (docs/RELEASING.md).
    public static let embedded = "0VUPtKLWnILhncxqDtAo7LW3vTxngZ+Y4ALrxqVRxEg="

    let key: Curve25519.Signing.PublicKey

    /// Throws `CatalogFailure.badKey` for anything but base64 of a raw 32-byte Ed25519 public key.
    public init(base64: String) throws {
        guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { throw CatalogFailure.badKey }
        self.key = key
    }
}
