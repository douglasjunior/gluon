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

    /// DXMT log level, msync where the variant has it (GLUON_MSYNC=0 disables it, an explicit WINEMSYNC wins), and
    /// the variant's own defaults.
    static func applyDefaults(variant: WineVariant, to env: inout [String: String]) {
        if env[EnvKey.dxmtLogLevel] == nil { env[EnvKey.dxmtLogLevel] = "error" }
        if variant.hasMsync && env[EnvKey.wineMsync] == nil && env.isOn(EnvKey.msync, default: true) {
            env[EnvKey.wineMsync] = "1"
        }
        env.merge(variant.environmentDefaults) { exported, _ in exported }
    }
}
