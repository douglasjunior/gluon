import Foundation

/// A Wine runtime Gluon can run a game on (ADR 0057). Its raw value names the runtime everywhere: the
/// `share/gluon/variant` marker, `runtimes/<variant>/`, `settings.json`, `games/<appid>.json`, the prefix's
/// `.gluon-variant` marker and the published `runtime-<variant>-<hash>` releases. Everything the launcher does
/// differently per variant is a property here, so no other type compares variants.
public enum WineVariant: String, CaseIterable, Codable, Sendable {
    /// CodeWeavers' Wine built for x86_64 and run under Rosetta 2, with msync and D3DMetal.
    case cx
    /// WineHQ Wine built for ARM64EC, aarch64 and i386, with FEX translating the game's x86 code (ADR 0056).
    case arm64

    /// The variant used when nothing else chooses one.
    public static let fallback = WineVariant.cx

    /// How the game's x86 code reaches the CPU.
    enum Translation: Equatable {
        /// Wine itself is x86_64 and runs under Rosetta 2.
        case rosetta
        /// Wine is native arm64 and FEX, loaded by Wine, emulates the game's x86 code.
        case fex
    }

    var translation: Translation {
        switch self {
        case .cx: return .rosetta
        case .arm64: return .fex
        }
    }

    /// The variant's Wine runs under Rosetta 2, which the Mac must have installed.
    public var needsRosetta: Bool { translation == .rosetta }

    /// Apple's D3DMetal is an x86_64 framework, so only a Wine that runs under Rosetta can load it.
    public var supportsD3DMetal: Bool { needsRosetta }

    /// msync is part of CodeWeavers' Wine; WineHQ Wine has no such option.
    var hasMsync: Bool { self == .cx }

    /// Environment defaults the variant's own components need; an exported variable wins.
    var environmentDefaults: [String: String] {
        switch self {
        case .cx:
            return [:]
        case .arm64:
            // WineHQ's ARM64EC CONTEXT carries only NZCV and TF of EFLAGS; FEX-darwin by default reloads PF, AF and
            // DF from it on every context sync, which would clear the values FEX keeps internally.
            return [EnvKey.fexCarryExtraEflags: "0"]
        }
    }

    /// The folder of 64-bit PE files in Wine's DLL directories (`lib/wine/<folder>`, a backend's `<folder>`).
    /// The 32-bit side is `i386-windows` for every variant.
    var windows64Folder: String {
        switch self {
        case .cx: return "x86_64-windows"
        case .arm64: return "aarch64-windows"
        }
    }

    /// The name Wine gives the user's folder in `drive_c/users`: CodeWeavers' Wine always uses "crossover",
    /// WineHQ Wine the login name.
    func profileName(login: String) -> String {
        switch self {
        case .cx: return "crossover"
        case .arm64: return login
        }
    }
}
