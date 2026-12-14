import Foundation

/// Where a variant's runtime stands against the catalog of this Gluon.app.
public enum RuntimeStatus: Equatable, Sendable {
    case notInstalled
    /// Installed and the one the catalog lists, or one the catalog does not list.
    case current
    /// Installed, but the catalog lists a runtime with another hash.
    case outdated
    /// A development runtime linked in by `gluon-setup install --runtime`; the app never updates or removes it.
    case linked

    public static func of(_ installed: InstalledRuntime?, release: RuntimeRelease?) -> RuntimeStatus {
        guard let installed else { return .notInstalled }
        if installed.isLinked { return .linked }
        guard let release else { return .current }
        return installed.hash == release.hash ? .current : .outdated
    }

    /// The runtime can run games now (an outdated one still runs until it is updated).
    public var isInstalled: Bool { self != .notInstalled }

    /// Nothing is left to download for it.
    public var isUpToDate: Bool { self == .current || self == .linked }
}
