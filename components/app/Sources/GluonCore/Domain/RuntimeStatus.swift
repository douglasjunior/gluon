import Foundation

/// Where a variant's runtime stands against the catalog of this Gluon.app.
public enum RuntimeStatus: Equatable, Sendable {
    case notInstalled
    /// Installed and the one the catalog lists, or one the catalog cannot judge (linked, or not listed).
    case current
    /// Installed, but the catalog lists a runtime with another hash.
    case outdated

    public static func of(_ installed: InstalledRuntime?, release: RuntimeRelease?) -> RuntimeStatus {
        guard let installed else { return .notInstalled }
        guard let release, !installed.isLinked else { return .current }
        return installed.hash == release.hash ? .current : .outdated
    }

    /// The runtime can run games now (an outdated one still runs until it is updated).
    public var isInstalled: Bool { self != .notInstalled }
}
