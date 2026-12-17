import Foundation
import GluonKit

/// A runtime found under `runtimes/<variant>`.
public struct InstalledRuntime: Equatable, Sendable {
    public var variant: WineVariant
    /// Its `share/gluon/runtime-hash`; nil for a runtime built locally, which records none.
    public var hash: String?
    /// A development runtime linked in by `gluon-setup install --runtime`; the app never updates or replaces it.
    public var isLinked: Bool

    public init(variant: WineVariant, hash: String?, isLinked: Bool) {
        self.variant = variant
        self.hash = hash
        self.isLinked = isLinked
    }
}
