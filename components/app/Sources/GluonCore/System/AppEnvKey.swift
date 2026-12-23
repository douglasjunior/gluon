import Foundation
import GluonKit

/// Single owner of Gluon environment variable names in GluonCore/Gluon.
public enum AppEnvKey {
    public static let steamStatusFile = EnvKey.steamStatusFile
    public static let dryRun = EnvKey.dryRun
    public static let enablerAnchorsDir = "GLUON_ENABLER_ANCHORS_DIR"
    public static let steamSupport = "GLUON_STEAM_SUPPORT"
    /// A tool folder that stands in for the one inside Gluon.app (development).
    public static let appTool = "GLUON_APP_TOOL"
    /// A local runtime catalog read instead of the published one (development); its signature is the file next to it
    /// with `.sig` appended, still checked (`RuntimeCatalogLoader`).
    public static let runtimeCatalog = "GLUON_RUNTIME_CATALOG"
    /// The base64 Ed25519 public key a `runtimeCatalog` file's signature is checked with instead of the embedded one
    /// (development; ignored without `runtimeCatalog`).
    public static let runtimeCatalogKey = "GLUON_RUNTIME_CATALOG_KEY"
    public static let root = "GLUON_ROOT"
    public static let enablerDisable = "GLUON_ENABLER_DISABLE"
    public static let enablerLog = "GLUON_ENABLER_LOG"
    /// The Gluon variables Steam gets: those the enabler inside it and the launcher of its games read. Never the whole
    /// `GLUON_` namespace, which the build and release tooling also uses, for secrets too. `SteamControlTests` keeps
    /// this in step with those readers.
    public static let readInSteam = EnvKey.gluonVariables.union([enablerAnchorsDir, steamSupport, enablerDisable,
                                                                 enablerLog])
    /// Not Gluon's: the user's login shell, which Steam gets like the rest of the session.
    public static let shell = "SHELL"

    public static func isDryRun(env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        env[dryRun] == "1"
    }
}
