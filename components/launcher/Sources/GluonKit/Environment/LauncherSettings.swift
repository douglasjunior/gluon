import Foundation

/// Defaults written by Gluon.app (Settings window) to `<app support>/settings.json`. They only supply DEFAULTS:
/// an explicit environment variable always wins.
struct LauncherSettings: Equatable {
    var overlayShim: Bool?
    var msync: Bool?
    var verboseLogging: Bool?

    init(overlayShim: Bool? = nil, msync: Bool? = nil, verboseLogging: Bool? = nil) {
        self.overlayShim = overlayShim
        self.msync = msync
        self.verboseLogging = verboseLogging
    }

    /// Translates the saved preferences into the environment variables the launcher already understands, unless
    /// the user exported them.
    func applyDefaults(to env: inout [String: String]) {
        if overlayShim == false && env[EnvKey.noOverlayShim] == nil { env[EnvKey.noOverlayShim] = "1" }
        if msync == false && env[EnvKey.msync] == nil { env[EnvKey.msync] = "0" }
        if verboseLogging == true && env[EnvKey.log] == nil { env[EnvKey.log] = "1" }
    }

    // MARK: Persistence

    /// $GLUON_APP_SUPPORT, else ~/Library/Application Support/gluon.
    static func file(ctx: Context, env: [String: String]) -> String {
        FS.join(env.nonEmpty(EnvKey.appSupport) ?? ctx.appSupportDir, "settings.json")
    }

    /// Missing file, invalid JSON or non-boolean values are ignored (nil = no preference).
    static func load(ctx: Context, env: [String: String]) -> LauncherSettings {
        guard let data = FS.readBytes(file(ctx: ctx, env: env)),
              let object = try? JSONSerialization.jsonObject(with: Data(data)) as? [String: Any]
        else { return LauncherSettings() }
        func flag(_ key: String) -> Bool? {
            guard let value = object[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
            return value.boolValue
        }
        return LauncherSettings(overlayShim: flag("overlayShim"), msync: flag("msync"),
                                verboseLogging: flag("verboseLogging"))
    }
}
