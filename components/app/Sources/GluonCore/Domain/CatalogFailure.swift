import Foundation

/// Why the runtime catalog could not be used (ADR 0057). Its description is the English line the log shows; the app
/// tells the user only that the runtimes could not be fetched (`RuntimeInstallFailure.catalogUnavailable`).
public enum CatalogFailure: Error, Equatable, Sendable, CustomStringConvertible {
    /// The public key to check the signature with is not a base64 Ed25519 key.
    case badKey
    /// The signature does not match the catalog's bytes, or is not a base64 Ed25519 signature.
    case badSignature
    /// Signed, but not a catalog this Gluon can read.
    case malformed(String)
    /// Signed, but older than a catalog accepted before: an old catalog served again.
    case rollback(sequence: Int64, highest: Int64)
    /// The catalog or its signature could not be fetched or read.
    case unreachable(String)
    /// The verified catalog could not be kept on disk.
    case storage(String)

    public var description: String {
        switch self {
        case .badKey: return "the runtime catalog key is missing or not a base64 Ed25519 public key"
        case .badSignature: return "the runtime catalog's signature does not match; refusing it"
        case .malformed(let detail): return "the runtime catalog is not usable: \(detail)"
        case let .rollback(sequence, highest):
            return "the runtime catalog has sequence \(sequence), older than \(highest) accepted before; refusing it"
        case .unreachable(let detail): return "could not get the runtime catalog: \(detail)"
        case .storage(let detail): return "could not keep the runtime catalog: \(detail)"
        }
    }
}
