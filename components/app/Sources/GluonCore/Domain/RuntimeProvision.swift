import Foundation
import GluonKit

/// How setup gets the runtimes it needs (ADR 0057).
public enum RuntimeProvision: Equatable, Sendable {
    /// The release from Gluon.app's catalog, unless that exact runtime is installed already.
    case download(WineVariant, RuntimeRelease)
    /// Development: runtimes built in the checkout, linked into `runtimes/<variant>`.
    case link([WineVariant: URL])
}
