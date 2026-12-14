import Foundation
import GluonKit

/// Filesystem locations. Everything derives from `home`, so tests and scratch runs can redirect it.
public struct Paths: Sendable {
    private static let stateFileName = "app-state.json"
    private static let anchorsFolderName = "anchors"
    private static let toolFolderName = "tool"
    private static let anchorsInTool = "share/gluon/anchors"

    public var home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    /// An empty value counts as unset, as in the launcher.
    private static func override(_ variable: String,
                                 env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard let value = env[variable], !value.isEmpty else { return nil }
        return URL(fileURLWithPath: value)
    }

    /// The same folder the launcher uses (`Context.appSupportDir`).
    public var appSupport: URL {
        URL(fileURLWithPath: Context.appSupportDir(env: ProcessInfo.processInfo.environment, home: home.path))
    }
    /// Where the installed tool and runtimes live inside `appSupport` (ADR 0057).
    public var layout: GluonLayout { GluonLayout(appSupport: appSupport.path) }
    /// The installed Steam compatibility tool that `compatibilitytools.d/gluon_proton` links to.
    public var toolDir: URL { URL(fileURLWithPath: layout.toolDir) }
    public var runtimesDir: URL { URL(fileURLWithPath: layout.runtimesDir) }
    public func runtimeDir(_ variant: WineVariant) -> URL { URL(fileURLWithPath: layout.runtimeDir(variant)) }

    public var stateFile: URL { appSupport.appendingPathComponent(Self.stateFileName) }
    public var settingsFile: URL { appSupport.appendingPathComponent(GluonSettings.fileName) }
    public var steamStatusFile: URL {
        Self.override(AppEnvKey.steamStatusFile) ?? appSupport.appendingPathComponent(Context.steamStatusFileName)
    }
    /// Where the app copies the anchor files for the enabler in Steam to read.
    public var installedAnchorsDir: URL {
        Self.override(AppEnvKey.enablerAnchorsDir) ?? appSupport.appendingPathComponent(Self.anchorsFolderName)
    }
    /// The anchor files the installed tool ships, which name the Steam builds it was validated on (or the override).
    public func shippedAnchorsDir(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        Self.override(AppEnvKey.enablerAnchorsDir, env: env) ?? Self.anchorsDir(inTool: toolDir)
    }
    /// The anchor files inside a tool folder.
    public static func anchorsDir(inTool tool: URL) -> URL { tool.appendingPathComponent(anchorsInTool) }
    /// Valve's legacycompat files fetched by setup; the launcher copies them to the root of the Steam library that
    /// holds a game (`LegacyCompat`).
    public var legacyCompatDir: URL { appSupport.appendingPathComponent(LegacyCompat.appSupportFolder) }
    public var backupsDir: URL { appSupport.appendingPathComponent("backups") }
    public var logsDir: URL { home.appendingPathComponent("Library/Logs/Gluon") }
    public var steamSupport: URL {
        Self.override(AppEnvKey.steamSupport) ?? home.appendingPathComponent("Library/Application Support/Steam")
    }
    public var downloads: URL { home.appendingPathComponent("Downloads") }

    /// What "Uninstall Gluon" deletes from `appSupport`: state, settings, the imported toolkit, fetched Valve files,
    /// the per-game files, the tool and the runtimes. Steam backups are kept.
    public var userData: [URL] {
        [stateFile, settingsFile, appSupport.appendingPathComponent(GptkLocation.appSupportFolder),
         appSupport.appendingPathComponent(Self.anchorsFolderName), legacyCompatDir,
         appSupport.appendingPathComponent(Context.steamStatusFileName),
         URL(fileURLWithPath: GameState.directory(appSupport: appSupport.path)), toolDir, runtimesDir]
    }

    public func removeUserData() {
        for item in userData { try? FileManager.default.removeItem(at: item) }
    }

    // MARK: Inside Gluon.app

    /// The tool setup installs: `GLUON_APP_TOOL` (development) or `Gluon.app/Contents/Resources/tool`.
    public static func bundledTool(bundle: Bundle = .main,
                                   env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        override(AppEnvKey.appTool, env: env) ?? bundledResource(toolFolderName, bundle: bundle)
    }

    /// The runtimes this app can install: `GLUON_RUNTIME_CATALOG` (development) or
    /// `Gluon.app/Contents/Resources/runtimes.json`.
    public static func runtimeCatalogFile(bundle: Bundle = .main,
                                          env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        override(AppEnvKey.runtimeCatalog, env: env) ?? bundledResource(RuntimeCatalog.fileName, bundle: bundle)
    }

    private static func bundledResource(_ name: String, bundle: Bundle) -> URL? {
        guard let url = bundle.resourceURL?.appendingPathComponent(name), url.entryExists else { return nil }
        return url
    }
}
