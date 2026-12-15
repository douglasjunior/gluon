import Foundation

/// What a runtime install is doing, for progress rows and cards.
public enum RuntimeInstallPhase: Equatable, Sendable {
    /// `total` is the size the catalog announced.
    case downloading(received: Int64, total: Int64)
    case verifying
    case unpacking
    /// The unpacked runtime's signature and notarization are checked (`RuntimeSignatureVerifier`).
    case checkingSignature

    /// The download's share of the whole, or nil once it is done (the later phases have no measurable length).
    public var fraction: Double? {
        guard case .downloading(let received, let total) = self, total > 0 else { return nil }
        return min(1, Double(received) / Double(total))
    }
}
