import Foundation
import GluonKit

/// Filesystem locations. Everything derives from `home`, so tests and scratch runs can redirect it.
public struct Paths {
    private static let stateFileName = "app-state.json"
    private static let anchorsFolderName = "anchors"
    /// Entries of `appSupport` that "Uninstall Gluon" deletes (Steam backups are kept).
    public static let userDataNames = [stateFileName, GluonSettings.fileName, GptkLocation.appSupportFolder,
                                       anchorsFolderName, LegacyCompat.appSupportFolder, Context.steamStatusFileName,
                                       GameState.folderName]

    public var home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    /// An empty value counts as unset, as in the launcher.
    private static func override(_ variable: String) -> URL? {
        guard let value = ProcessInfo.processInfo.environment[variable], !value.isEmpty else { return nil }
        return URL(fileURLWithPath: value)
    }

    /// The same folder the launcher uses (`Context.appSupportDir`).
    public var appSupport: URL {
        URL(fileURLWithPath: Context.appSupportDir(env: ProcessInfo.processInfo.environment, home: home.path))
    }
    public var stateFile: URL { appSupport.appendingPathComponent(Self.stateFileName) }
    public var settingsFile: URL { appSupport.appendingPathComponent(GluonSettings.fileName) }
    public var steamStatusFile: URL {
        Self.override(AppEnvKey.steamStatusFile) ?? appSupport.appendingPathComponent(Context.steamStatusFileName)
    }
    /// Where the app copies the anchor files for the enabler in Steam to read.
    public var installedAnchorsDir: URL {
        Self.override(AppEnvKey.enablerAnchorsDir) ?? appSupport.appendingPathComponent(Self.anchorsFolderName)
    }
    /// The anchor files this Gluon ships, which name the Steam builds it was validated on (the override, or the
    /// runtime's copy; the installed copy when there is no runtime).
    public func shippedAnchorsDir(
        runtime: URL?,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = env[AppEnvKey.enablerAnchorsDir], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if let runtime { return Self.runtimeAnchorsDir(runtime) }
        return installedAnchorsDir
    }
    /// The anchor files inside a runtime.
    public static func runtimeAnchorsDir(_ runtime: URL) -> URL {
        runtime.appendingPathComponent("share/gluon/anchors")
    }
    /// One `<appid>.json` per game (`GameState`), written by the launcher and by this app.
    public var gamesDir: URL { appSupport.appendingPathComponent(GameState.folderName) }
    /// Valve's legacycompat files fetched by setup, which the launcher copies into each prefix.
    public var legacyCompatDir: URL { appSupport.appendingPathComponent(LegacyCompat.appSupportFolder) }
    public var backupsDir: URL { appSupport.appendingPathComponent("backups") }
    public var logsDir: URL { home.appendingPathComponent("Library/Logs/Gluon") }
    public var steamSupport: URL {
        Self.override(AppEnvKey.steamSupport) ?? home.appendingPathComponent("Library/Application Support/Steam")
    }
    public var downloads: URL { home.appendingPathComponent("Downloads") }

    /// Deletes the state, settings, imported toolkit and fetched Valve files that Gluon keeps in `appSupport`.
    public func removeUserData() {
        for name in Self.userDataNames {
            try? FileManager.default.removeItem(at: appSupport.appendingPathComponent(name))
        }
    }

    /// Runtime dir: `GLUON_APP_RUNTIME` (development) or `Gluon.app/Contents/Resources/runtime`.
    public static func runtimeDir(bundle: Bundle = .main,
                                  env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let override = env[AppEnvKey.appRuntime], !override.isEmpty { return URL(fileURLWithPath: override) }
        let bundled = bundle.resourceURL?.appendingPathComponent("runtime")
        if let bundled, FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        return nil
    }
}
