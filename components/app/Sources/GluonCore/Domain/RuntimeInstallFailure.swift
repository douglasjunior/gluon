import Foundation
import GluonKit

/// Why a runtime did not install (ADR 0057), one case per remedy the user has, so Gluon.app can say what to do. Its
/// description is the English line logs and `gluon-setup` print; the app's wording is in
/// `RuntimeInstallFailure+Presentation.swift`.
public enum RuntimeInstallFailure: Error, Equatable, Sendable, CustomStringConvertible {
    /// The volume lacks the space an install needs (`RuntimeRelease.requiredDiskBytes`).
    case noSpace(needed: Int64, available: Int64)
    /// The download did not finish or could not start.
    case network(String)
    /// The downloaded archive does not match the catalog's size and SHA-256.
    case checksumMismatch
    /// The archive could not be unpacked, or does not hold the runtime the catalog names.
    case unpackFailed(String)
    /// A game runs on the installed runtime (`RuntimeLock`), so it cannot be replaced or removed now.
    case inUse(WineVariant)
    /// This copy of Gluon lists no runtime to download (`runtimes.json`).
    case noCatalog
    /// The runtime runs under Rosetta, which did not install.
    case rosettaMissing
    /// Anything else, such as a folder that cannot be written.
    case other(String)

    public var description: String {
        switch self {
        case let .noSpace(needed, available):
            return "not enough free space: the install needs \(needed) bytes and \(available) are free"
        case .network(let detail): return "could not download the runtime: \(detail)"
        case .checksumMismatch: return "the downloaded runtime does not match its size and checksum; refusing it"
        case .unpackFailed(let detail): return "could not unpack the runtime: \(detail)"
        case .inUse(let variant): return "a game is running on the \(variant.rawValue) runtime"
        case .noCatalog: return "this copy of Gluon lists no runtime to download"
        case .rosettaMissing: return "Rosetta is not installed, and this runtime needs it"
        case .other(let detail): return detail
        }
    }
}
