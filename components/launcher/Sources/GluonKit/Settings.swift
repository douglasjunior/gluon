import Foundation

/// Defaults written by Gluon.app (Settings window) to `<app support>/settings.json`. They only supply DEFAULTS:
/// an explicit environment variable always wins. Mirrors `load_settings` in launcher/gluon.
public struct LauncherSettings: Equatable {
    public var overlayShim: Bool?
    public var msync: Bool?
    public var verboseLogging: Bool?
    public init(overlayShim: Bool? = nil, msync: Bool? = nil, verboseLogging: Bool? = nil) {
        self.overlayShim = overlayShim; self.msync = msync; self.verboseLogging = verboseLogging
    }

    /// $GLUON_APP_SUPPORT, else ~/Library/Application Support/gluon.
    public static func file(ctx: Context, env: [String: String]) -> String {
        let dir = env["GLUON_APP_SUPPORT"].flatMap { $0.isEmpty ? nil : $0 } ?? ctx.expand("Library/Application Support/gluon")
        return FS.join(dir, "settings.json")
    }

    /// Missing file, invalid JSON or non-boolean values are ignored (nil = no preference).
    public static func load(ctx: Context, env: [String: String]) -> LauncherSettings {
        guard let data = FS.readBytes(file(ctx: ctx, env: env)),
              let obj = try? JSONSerialization.jsonObject(with: Data(data)) as? [String: Any] else { return LauncherSettings() }
        func flag(_ k: String) -> Bool? {
            guard let v = obj[k] as? NSNumber, CFGetTypeID(v) == CFBooleanGetTypeID() else { return nil }
            return v.boolValue
        }
        return LauncherSettings(overlayShim: flag("overlayShim"), msync: flag("msync"), verboseLogging: flag("verboseLogging"))
    }
}
