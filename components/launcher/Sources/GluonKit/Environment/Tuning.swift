import Foundation

/// Pure performance and logging defaults. Every value is only a default: an exported variable always wins.
enum Tuning {
    /// WINEDEBUG derived from GLUON_LOG: 1 keeps errors, 2 adds fixme, anything else silences Wine (logging costs CPU).
    static func applyLogging(to env: inout [String: String]) {
        guard env[EnvKey.wineDebug] == nil else { return }
        switch env[EnvKey.log] ?? "" {
        case "1": env[EnvKey.wineDebug] = "err+all"
        case "2": env[EnvKey.wineDebug] = "err+all,fixme+all"
        default: env[EnvKey.wineDebug] = "-all"
        }
    }

    /// DXMT log level and msync. msync ships with the CodeWeavers Wine base only; GLUON_MSYNC=0 disables it and an
    /// explicit WINEMSYNC wins.
    static func applyDefaults(variant: String, to env: inout [String: String]) {
        if env[EnvKey.dxmtLogLevel] == nil { env[EnvKey.dxmtLogLevel] = "error" }
        let msyncAllowed = (env[EnvKey.msync] ?? "1") != "0"
        if variant == Context.Variant.codeWeavers && env[EnvKey.wineMsync] == nil && msyncAllowed {
            env[EnvKey.wineMsync] = "1"
        }
    }
}
