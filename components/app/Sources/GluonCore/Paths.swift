import Foundation

/// Filesystem locations. Everything derives from `home`, so tests and scratch runs can redirect it.
public struct Paths {
    public var home: URL
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    public var appSupport: URL {
        if let o = ProcessInfo.processInfo.environment["GLUON_APP_SUPPORT"] { return URL(fileURLWithPath: o) }
        return home.appendingPathComponent("Library/Application Support/gluon")
    }
    public var stateFile: URL { appSupport.appendingPathComponent("app-state.json") }
    public var settingsFile: URL { appSupport.appendingPathComponent("settings.json") }
    public var gptkDir: URL {
        if let o = ProcessInfo.processInfo.environment["GLUON_GPTK_DIR"] { return URL(fileURLWithPath: o) }
        return appSupport.appendingPathComponent("gptk")
    }
    public var backupsDir: URL { appSupport.appendingPathComponent("backups") }
    public var logsDir: URL { home.appendingPathComponent("Library/Logs/Gluon") }
    public var steamSupport: URL {
        if let o = ProcessInfo.processInfo.environment["GLUON_STEAM_SUPPORT"] { return URL(fileURLWithPath: o) }
        return home.appendingPathComponent("Library/Application Support/Steam")
    }
    public var downloads: URL { home.appendingPathComponent("Downloads") }

    /// Runtime dir: `GLUON_APP_RUNTIME` (development) or `Gluon.app/Contents/Resources/runtime`.
    public static func runtimeDir(bundle: Bundle = .main,
                                  env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let o = env["GLUON_APP_RUNTIME"] { return URL(fileURLWithPath: o) }
        let u = bundle.resourceURL?.appendingPathComponent("runtime")
        if let u, FileManager.default.fileExists(atPath: u.path) { return u }
        return nil
    }
}
