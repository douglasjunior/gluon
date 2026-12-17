import Foundation

/// Where Gluon's installed pieces live inside its app-support folder (ADR 0057). The app installs them and the
/// launcher reads them; neither spells these paths anywhere else.
public struct GluonLayout: Equatable, Sendable {
    /// Gluon's app-support folder (`Context.appSupportDir`).
    public let appSupport: String

    public init(appSupport: String) { self.appSupport = appSupport }

    /// The Steam compatibility tool `compatibilitytools.d/gluon_proton` links to: the launcher, its manifests, the
    /// Steam enabler and its anchors.
    public var toolDir: String { FileSystem.join(appSupport, "tool") }

    /// The folder holding one installed runtime per variant.
    public var runtimesDir: String { FileSystem.join(appSupport, "runtimes") }

    /// The installed runtime of `variant`.
    public func runtimeDir(_ variant: WineVariant) -> String { FileSystem.join(runtimesDir, variant.rawValue) }
}
