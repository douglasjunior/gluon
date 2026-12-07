import Foundation
import GluonKit

/// Single owner of Gluon environment variable names in GluonCore/Gluon.
public enum AppEnvKey {
    public static let appSupport = EnvKey.appSupport
    public static let steamStatusFile = EnvKey.steamStatusFile
    public static let gptkDir = EnvKey.gptkDir
    public static let dryRun = EnvKey.dryRun
    public static let enablerAnchorsDir = "GLUON_ENABLER_ANCHORS_DIR"
    public static let steamSupport = "GLUON_STEAM_SUPPORT"
    public static let appRuntime = "GLUON_APP_RUNTIME"
    public static let runtime = "GLUON_RUNTIME"
    public static let root = "GLUON_ROOT"

    public static func isDryRun(env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        env[dryRun] == "1"
    }
}
