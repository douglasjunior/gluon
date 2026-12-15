import Foundation
import GluonKit

/// How a published runtime's format (`RuntimeRelease.runtimeFormat`) compares with the one this Gluon runs
/// (`RuntimeMarker.format`). Only a runtime of the same format is installed (ADR 0057).
public enum RuntimeFormatMatch: Equatable, Sendable {
    case compatible
    /// The runtime was built for a newer Gluon: the user updates Gluon to get it.
    case needsNewerGluon
    /// The runtime was built for an older Gluon. The catalog always lists runtimes built from the same commit as the
    /// newest app, so this means a broken catalog; the runtime is not used.
    case runtimeTooOld

    public static func of(runtimeFormat: Int, appFormat: Int = RuntimeMarker.format) -> RuntimeFormatMatch {
        if runtimeFormat == appFormat { return .compatible }
        return runtimeFormat > appFormat ? .needsNewerGluon : .runtimeTooOld
    }
}
