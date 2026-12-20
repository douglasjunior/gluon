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

    /// The oldest macOS the variant's runtime runs on. The arm64 variant's Wine starts `wine.app` in the 4 KB page mode
    /// FEX needs through `posix_spawnattr_set_4k_page_size_np`, which macOS 26 introduced. The same number is
    /// `min_macos` in scripts/lib/common.sh, which builds the runtime for it.
    public var minimumMacOS: OperatingSystemVersion {
        switch self {
        case .cx: return OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        case .arm64: return OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        }
    }

    /// The runtime can run on this macOS.
    public func isSupported(on version: OperatingSystemVersion) -> Bool {
        let needed = minimumMacOS
        return (version.majorVersion, version.minorVersion, version.patchVersion)
            >= (needed.majorVersion, needed.minorVersion, needed.patchVersion)
    }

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

    /// The runtime has a Direct3D 12 backend, so a game that needs Direct3D 12 can run on it. Today that is D3DMetal
    /// alone, which is why this follows `supportsD3DMetal`; a Direct3D 12 backend that works on the native arm64
    /// runtime makes this true for it, and every rule that asks (the choice of a runtime, the Home menu, the
    /// suggestions after a failed run) follows without another change.
    public var supportsD3D12: Bool { supportsD3DMetal }

    /// The runtime gives the game what it requires.
    public func satisfies(_ requirement: RuntimeRequirement) -> Bool {
        switch requirement {
        case .none: return true
        case .direct3D12: return supportsD3D12
        case .d3dMetal: return supportsD3DMetal
        }
    }

    /// A game can run on this runtime: this macOS runs it, and it satisfies what the game requires. The one rule
    /// behind the runtime a launch picks in place of a suggestion, the runtimes Home lets the user choose and the
    /// runtime a failed run is offered.
    public func runs(requiring requirement: RuntimeRequirement, on version: OperatingSystemVersion) -> Bool {
        isSupported(on: version) && satisfies(requirement)
    }

    /// The runtime a game that requires `requirement` runs on when this runtime is the suggestion: the first runtime
    /// that runs it on this macOS. Nil when this runtime gives the game what it requires, or when no runtime runs it
    /// here. The one rule behind a launch's choice and the setup's DirectX 12 note.
    public func replacement(for requirement: RuntimeRequirement, on version: OperatingSystemVersion) -> WineVariant? {
        guard !satisfies(requirement) else { return nil }
        return Self.allCases.first { $0.runs(requiring: requirement, on: version) }
    }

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

extension OperatingSystemVersion {
    /// "26", "15.4" or "15.4.1": the version as people write it, without trailing zeros.
    public var shortText: String {
        var parts = [majorVersion]
        if minorVersion != 0 || patchVersion != 0 { parts.append(minorVersion) }
        if patchVersion != 0 { parts.append(patchVersion) }
        return parts.map(String.init).joined(separator: ".")
    }
}
