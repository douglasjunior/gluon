import Foundation

/// Filesystem locations. Everything derives from `home`, so tests and scratch runs can redirect it.
public struct Paths {
    /// Entries of `appSupport` that "Uninstall Gluon" deletes (Steam backups are kept).
    public static let userDataNames = ["app-state.json", "settings.json", "gptk", "anchors", "steam-status.jsonl"]

    public var home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    /// An empty value counts as unset, as in the launcher.
    private static func override(_ variable: String) -> URL? {
        guard let value = ProcessInfo.processInfo.environment[variable], !value.isEmpty else { return nil }
        return URL(fileURLWithPath: value)
    }

    public var appSupport: URL {
        Self.override(AppEnvKey.appSupport) ?? home.appendingPathComponent("Library/Application Support/gluon")
    }
    public var stateFile: URL { appSupport.appendingPathComponent("app-state.json") }
    public var settingsFile: URL { appSupport.appendingPathComponent("settings.json") }
    public var steamStatusFile: URL {
        Self.override(AppEnvKey.steamStatusFile) ?? appSupport.appendingPathComponent("steam-status.jsonl")
    }
    public var anchorsDir: URL {
        Self.override(AppEnvKey.enablerAnchorsDir) ?? appSupport.appendingPathComponent("anchors")
    }
    public func resolvedAnchorsDir(
        runtime: URL?,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = env[AppEnvKey.enablerAnchorsDir], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if let runtime {
            return runtime.appendingPathComponent("share/gluon/anchors")
        }
        return appSupport.appendingPathComponent("anchors")
    }
    public var backupsDir: URL { appSupport.appendingPathComponent("backups") }
    public var logsDir: URL { home.appendingPathComponent("Library/Logs/Gluon") }
    public var steamSupport: URL {
        Self.override(AppEnvKey.steamSupport) ?? home.appendingPathComponent("Library/Application Support/Steam")
    }
    public var downloads: URL { home.appendingPathComponent("Downloads") }

    /// Deletes the state, settings and imported toolkit that Gluon keeps in `appSupport`.
    public func removeUserData() {
        for name in Self.userDataNames {
            try? FileManager.default.removeItem(at: appSupport.appendingPathComponent(name))
        }
    }

    /// Runtime dir: `GLUON_APP_RUNTIME` (development) or `Gluon.app/Contents/Resources/runtime`.
    public static func runtimeDir(bundle: Bundle = .main,
                                  env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let override = env[AppEnvKey.appRuntime] { return URL(fileURLWithPath: override) }
        let bundled = bundle.resourceURL?.appendingPathComponent("runtime")
        if let bundled, FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        return nil
    }
}
