import Foundation

/// The single owner of the runtime a launch runs on (ADR 0057). The first rule that applies wins: an explicit runtime
/// directory (GLUON_RUNTIME_ROOT), GLUON_VARIANT, the user's choice for the game, the game's quirk, the default chosen
/// at setup, then `WineVariant.fallback`. The quirk and the default are suggestions: one the Mac's macOS cannot run is
/// skipped, and so is one without a Direct3D 12 backend (`WineVariant.supportsD3D12`) when the game needs it: the
/// first runtime that has one and runs here takes its place. The other rules are the user's word, so a variant they
/// name that the Mac cannot run stops the launch, and one without Direct3D 12 runs the game as asked.
/// `choose` is the pure rule; `resolve` reads what it needs. Gluon.app asks
/// `effective` and `defaultFor` for what the launcher would pick without the two environment rules.
public enum VariantResolver {
    /// The rule that chose the variant.
    indirect enum Source: Equatable {
        case runtimeRoot
        case variable
        case game
        case quirk
        case settings
        case fallback
        /// The game needs Direct3D 12, and the rule it names chose a runtime without it.
        case needsD3D12(from: Source)

        /// The rule names a variant the user asked for, which is used or refused, never replaced.
        var isUsersWord: Bool {
            switch self {
            case .runtimeRoot, .variable, .game: return true
            case .quirk, .settings, .fallback, .needsD3D12: return false
            }
        }

        /// Why a missing runtime is wanted, which Gluon.app words for the user.
        var pendingReason: RuntimeRequest.Reason {
            if case .needsD3D12 = self { return .needsD3D12 }
            return .variantChosen
        }

        /// The rule as the dry run and the launcher's notices name it.
        var description: String {
            switch self {
            case .runtimeRoot: return EnvKey.runtimeRoot
            case .variable: return EnvKey.variant
            case .game: return "the game's choice in Gluon.app"
            case .quirk: return "the game's quirk"
            case .settings: return "the default variant in \(GluonSettings.fileName)"
            case .fallback: return "the built-in default"
            case .needsD3D12(let from): return "the game's need for Direct3D 12, in place of \(from.description)"
            }
        }
    }

    /// The choices below GLUON_RUNTIME_ROOT, in the order they apply; nil where a rule chooses nothing.
    struct Choices: Equatable {
        var variable: WineVariant?
        var game: WineVariant?
        var quirk: WineVariant?
        var settings: WineVariant?
        /// The game cannot run without a Direct3D 12 backend (`D3D12Routing`).
        var needsD3D12 = false
    }

    struct Resolution: Equatable {
        let variant: WineVariant
        let source: Source
        /// The runtime directory: GLUON_RUNTIME_ROOT, else the variant's directory in Gluon's layout.
        let runtime: String
        /// `runtime` holds the runtime of `variant`.
        let isInstalled: Bool
    }

    enum Failure: Error, CustomStringConvertible, Equatable {
        case notARuntime(String)
        /// `macOS` is this Mac's version as `OperatingSystemVersion.shortText` writes it.
        case needsNewerMacOS(WineVariant, source: Source, macOS: String)
        /// The game needs Direct3D 12 and no runtime that runs on this macOS has it. `variant` is the one that was
        /// chosen, which does not.
        case noD3D12Runtime(WineVariant, source: Source, macOS: String)

        var description: String {
            switch self {
            case .notARuntime(let root):
                return "\(EnvKey.runtimeRoot)=\(root) is not a Gluon runtime (no \(RuntimeMarker.variantFile) naming "
                    + "a variant)"
            case let .needsNewerMacOS(variant, source, macOS):
                return "the \(variant.rawValue) runtime (chosen by \(source.description)) needs macOS "
                    + "\(variant.minimumMacOS.shortText) or later, and this Mac has macOS \(macOS)"
            case let .noD3D12Runtime(variant, source, macOS):
                return "the game needs Direct3D 12, which the \(variant.rawValue) runtime (chosen by "
                    + "\(source.description)) does not have, and no runtime that has it runs on macOS \(macOS)"
            }
        }
    }

    // MARK: Pure decision

    /// The runtime a game runs on when the launcher is started without GLUON_RUNTIME_ROOT or GLUON_VARIANT: the
    /// user's choice for the game, else `defaultFor`. The game's need for Direct3D 12 is the one the launcher last
    /// recorded in `game`.
    public static func effective(appId: String, game: GameState, settings: GluonSettings,
                                 macOS: OperatingSystemVersion) -> WineVariant {
        let picked = choices(appId: appId, game: game.variant, needsD3D12: game.needsD3D12, settings: settings,
                             env: [:])
        return choose(picked, macOS: macOS).variant
    }

    /// The runtime a game follows when the user chose none for it: its quirk, else the default chosen at setup, else
    /// the first one with Direct3D 12 when the game needs it.
    public static func defaultFor(appId: String, needsD3D12: Bool, settings: GluonSettings,
                                  macOS: OperatingSystemVersion) -> WineVariant {
        let picked = choices(appId: appId, game: nil, needsD3D12: needsD3D12, settings: settings, env: [:])
        return choose(picked, macOS: macOS).variant
    }

    /// The choices that come from the game's files and the quirk table, which `effective`, `defaultFor` and `resolve`
    /// share.
    private static func choices(appId: String, game: WineVariant?, needsD3D12: Bool, settings: GluonSettings,
                                env: [String: String]) -> Choices {
        Choices(game: game, quirk: Quirks.variant(for: appId, env: env), settings: settings.defaultVariant,
                needsD3D12: needsD3D12)
    }

    /// The runtime the first rule that applies picks. When that rule is a suggestion and the game needs Direct3D 12,
    /// the pick is replaced by the first runtime that has it and runs here (`needsD3D12`). With none, the pick stays
    /// as it was and `requireD3D12` refuses it.
    /// `candidates` are the runtimes that may replace it, in the order they are tried; the tests narrow them.
    static func choose(_ choices: Choices, macOS: OperatingSystemVersion,
                       candidates: [WineVariant] = WineVariant.allCases) -> (variant: WineVariant, source: Source) {
        let pick = firstApplicable(choices, macOS: macOS)
        guard choices.needsD3D12, !pick.source.isUsersWord, !pick.variant.supportsD3D12,
              let replacement = candidates.first(where: { $0.runs(needingD3D12: true, on: macOS) })
        else { return pick }
        return (replacement, .needsD3D12(from: pick.source))
    }

    private static func firstApplicable(_ choices: Choices, macOS: OperatingSystemVersion)
        -> (variant: WineVariant, source: Source) {
        let ordered: [(WineVariant?, Source)] = [(choices.variable, .variable), (choices.game, .game),
                                                 (choices.quirk, .quirk), (choices.settings, .settings)]
        for case let (variant?, source) in ordered where source.isUsersWord || variant.isSupported(on: macOS) {
            return (variant, source)
        }
        return (WineVariant.fallback, .fallback)
    }

    /// GLUON_VARIANT as a variant (case-insensitive); nil when unset or, with a notice, when it names none.
    static func variable(env: [String: String], notices: inout [String]) -> WineVariant? {
        guard let raw = env.nonEmpty(EnvKey.variant) else { return nil }
        if let variant = WineVariant(rawValue: raw.lowercased()) { return variant }
        let known = WineVariant.allCases.map(\.rawValue).joined(separator: ", ")
        notices.append("gluon: \(EnvKey.variant)=\(raw) is not a variant (\(known)), ignoring it\n")
        return nil
    }

    // MARK: Effects

    /// The runtime this launch runs on, for a game that needs Direct3D 12 or not (`D3D12Routing`). Throws when
    /// GLUON_RUNTIME_ROOT names a directory that holds no runtime, the user chose a variant this Mac's macOS cannot
    /// run, or the game needs Direct3D 12 and no runtime here has it; a variant whose runtime is not installed is a
    /// resolution with `isInstalled` false, for the caller to report.
    static func resolve(env: [String: String], appSupport: String, needsD3D12: Bool, ops: Ops) throws -> Resolution {
        if let root = env.nonEmpty(EnvKey.runtimeRoot) {
            guard let variant = RuntimeMarker.read(at: root)?.variant else { throw Failure.notARuntime(root) }
            try requireSupported(variant, source: .runtimeRoot, macOS: ops.macOS)
            return Resolution(variant: variant, source: .runtimeRoot, runtime: root, isInstalled: true)
        }
        let appId = Context.appId(env)
        var notices: [String] = []
        var picked = choices(appId: appId, game: GameState.load(appSupport: appSupport, appId: appId).variant,
                             needsD3D12: needsD3D12, settings: GluonSettings.load(appSupport: appSupport), env: env)
        picked.variable = variable(env: env, notices: &notices)
        notices.forEach(ops.notice)
        let (variant, source) = choose(picked, macOS: ops.macOS)
        try requireSupported(variant, source: source, macOS: ops.macOS)
        try requireD3D12(variant, source: source, needsD3D12: needsD3D12, macOS: ops.macOS)
        let runtime = GluonLayout(appSupport: appSupport).runtimeDir(variant)
        return Resolution(variant: variant, source: source, runtime: runtime,
                          isInstalled: RuntimeMarker.read(at: runtime)?.variant == variant)
    }

    private static func requireSupported(_ variant: WineVariant, source: Source, macOS: OperatingSystemVersion) throws {
        guard variant.isSupported(on: macOS) else {
            throw Failure.needsNewerMacOS(variant, source: source, macOS: macOS.shortText)
        }
    }

    /// `choose` found no runtime with Direct3D 12 for a game that needs it. The user's word is not checked: they
    /// named the runtime, and the game runs on it as they asked.
    static func requireD3D12(_ variant: WineVariant, source: Source, needsD3D12: Bool,
                             macOS: OperatingSystemVersion) throws {
        guard needsD3D12, !source.isUsersWord, !variant.supportsD3D12 else { return }
        throw Failure.noD3D12Runtime(variant, source: source, macOS: macOS.shortText)
    }
}
