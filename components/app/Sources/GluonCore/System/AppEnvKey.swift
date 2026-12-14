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
    /// A `runtimes.json` that stands in for the one inside Gluon.app (development).
    public static let runtimeCatalog = "GLUON_RUNTIME_CATALOG"
    public static let root = "GLUON_ROOT"

    public static func isDryRun(env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        env[dryRun] == "1"
    }
}
