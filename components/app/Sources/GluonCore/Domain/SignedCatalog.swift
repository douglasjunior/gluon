import Foundation

/// A runtime catalog as published: the exact bytes of `runtimes.json` and its detached signature, base64 of an
/// Ed25519 signature over those bytes (ADR 0057). Nothing in it is trusted until `verified` accepts it.
public struct SignedCatalog: Equatable, Sendable {
    public var catalog: Data
    public var signature: Data

    public init(catalog: Data, signature: Data) {
        self.catalog = catalog
        self.signature = signature
    }

    /// The catalog, once its signature matches `key` and its sequence is not below `highest`, the highest sequence
    /// accepted before (nil when none was). An equal sequence is the same catalog fetched again. Throws a
    /// `CatalogFailure`.
    public func verified(by key: CatalogPublicKey, notBelow highest: Int64?) throws -> RuntimeCatalog {
        guard let text = String(data: signature, encoding: .utf8),
              let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              key.key.isValidSignature(raw, for: catalog) else { throw CatalogFailure.badSignature }
        let decoded = try RuntimeCatalog.decode(catalog)
        if let highest, decoded.sequence < highest {
            throw CatalogFailure.rollback(sequence: decoded.sequence, highest: highest)
        }
        return decoded
    }
}
