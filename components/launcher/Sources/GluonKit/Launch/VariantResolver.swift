import Foundation

/// The single owner of the runtime a launch runs on (ADR 0057). The first rule that applies wins: an explicit runtime
/// directory (GLUON_RUNTIME_ROOT), GLUON_VARIANT, the user's choice for the game, the game's quirk, the default chosen
/// at setup, then `WineVariant.fallback`. The quirk and the default are suggestions: one the Mac's macOS cannot run is
/// skipped, and so is one that does not satisfy what the game requires (`RuntimeRequirement`): the first runtime that
/// does and runs here takes its place. The other rules are the user's word, so a variant they name that the Mac cannot
/// run stops the launch, and one that lacks what the game requires runs the game as asked.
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
        /// The game requires what the runtime the rule `from` chose does not have.
        case required(RuntimeRequirement, from: Source)

        /// The rule reads the environment, which for a game comes from its launch options.
        var isEnvironment: Bool {
            switch self {
            case .runtimeRoot, .variable: return true
            case .game, .quirk, .settings, .fallback, .required: return false
            }
        }

        /// The rule names a variant the user asked for, which is used or refused, never replaced.
        var isUsersWord: Bool {
            switch self {
            case .runtimeRoot, .variable, .game: return true
            case .quirk, .settings, .fallback, .required: return false
            }
        }

        /// Why a missing runtime is wanted, which Gluon.app words for the user.
        var pendingReason: RuntimeRequest.Reason {
            if case .required(let requirement, _) = self { return RuntimeRequest.Reason(replacingFor: requirement) }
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
            case let .required(requirement, from):
                return "the game's need for \(requirement.name), in place of \(from.description)"
            }
        }
    }

    /// The choices below GLUON_RUNTIME_ROOT, in the order they apply; nil where a rule chooses nothing.
    struct Choices: Equatable {
        var variable: WineVariant?
        var game: WineVariant?
        var quirk: WineVariant?
        var settings: WineVariant?
        /// What the game requires of its runtime (`D3D12Routing`).
        var requirement = RuntimeRequirement.none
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
        /// No runtime that runs on this macOS satisfies what the game requires. `variant` is the one that was
        /// chosen, which does not.
        case noRuntimeSatisfies(RuntimeRequirement, WineVariant, source: Source, macOS: String)

        var description: String {
            switch self {
            case .notARuntime(let root):
                return "\(EnvKey.runtimeRoot)=\(root) is not a Gluon runtime (no \(RuntimeMarker.variantFile) naming "
                    + "a variant)"
            case let .needsNewerMacOS(variant, source, macOS):
                return "the \(variant.rawValue) runtime (chosen by \(source.description)) needs macOS "
                    + "\(variant.minimumMacOS.shortText) or later, and this Mac has macOS \(macOS)"
            case let .noRuntimeSatisfies(requirement, variant, source, macOS):
                return "the game needs \(requirement.name), which the \(variant.rawValue) runtime (chosen by "
                    + "\(source.description)) does not have, and no runtime that has it runs on macOS \(macOS)"
            }
        }
    }

    // MARK: Pure decision

    /// What the game requires of its runtime, for a caller that has no command line of the game: what its last start
    /// recorded (`D3D12Routing.follow`).
    public static func requirement(appId: String, game: GameState) -> RuntimeRequirement {
        D3D12Routing.follow(game.lastStart, env: [EnvKey.steamAppId: appId]).requirement
    }

    /// The runtime a game runs on when the launcher is started without GLUON_RUNTIME_ROOT or GLUON_VARIANT: the
    /// user's choice for the game, else `defaultFor`, for the `requirement` of the game.
    public static func effective(appId: String, game: GameState, settings: GluonSettings,
                                 macOS: OperatingSystemVersion) -> WineVariant {
        let picked = choices(appId: appId, game: game.variant, requirement: requirement(appId: appId, game: game),
                             settings: settings, env: [:])
        return choose(picked, macOS: macOS).variant
    }

    /// The runtime a game follows when the user chose none for it: its quirk, else the default chosen at setup, else
    /// the first one that satisfies what the game requires.
    public static func defaultFor(appId: String, requirement: RuntimeRequirement, settings: GluonSettings,
                                  macOS: OperatingSystemVersion) -> WineVariant {
        let picked = choices(appId: appId, game: nil, requirement: requirement, settings: settings, env: [:])
        return choose(picked, macOS: macOS).variant
    }

    /// The runtime `resolution` runs on when the game's launch options chose it over what `effective` picks: an
    /// environment rule named it, or the environment changed what Gluon alone would pick (GLUON_NO_QUIRKS).
    static func launchOptionsVariant(_ resolution: Resolution, appId: String, game: GameState,
                                     settings: GluonSettings, macOS: OperatingSystemVersion) -> WineVariant? {
        let own = effective(appId: appId, game: game, settings: settings, macOS: macOS)
        return resolution.source.isEnvironment || resolution.variant != own ? resolution.variant : nil
    }

    /// The choices that come from the game's files and the quirk table, which `effective`, `defaultFor` and `resolve`
    /// share.
    private static func choices(appId: String, game: WineVariant?, requirement: RuntimeRequirement,
                                settings: GluonSettings, env: [String: String]) -> Choices {
        Choices(game: game, quirk: Quirks.variant(for: appId, env: env), settings: settings.defaultVariant,
                requirement: requirement)
    }

    /// The runtime the first rule that applies picks. When that rule is a suggestion and its runtime does not satisfy
    /// what the game requires, the pick is replaced by the first runtime that does and runs here (`required`). With
    /// none, the pick stays as it was and `requireSatisfied` refuses it.
    static func choose(_ choices: Choices, macOS: OperatingSystemVersion) -> (variant: WineVariant, source: Source) {
        let pick = firstApplicable(choices, macOS: macOS)
        let requirement = choices.requirement
        guard !pick.source.isUsersWord, let replacement = pick.variant.replacement(for: requirement, on: macOS)
        else { return pick }
        return (replacement, .required(requirement, from: pick.source))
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

    /// The runtime this launch runs on, for a game that requires `requirement` (`D3D12Routing`). Throws when
    /// GLUON_RUNTIME_ROOT names a directory that holds no runtime, the user chose a variant this Mac's macOS cannot
    /// run, or no runtime here satisfies the game; a variant whose runtime is not installed is a resolution with
    /// `isInstalled` false, for the caller to report.
    static func resolve(env: [String: String], appSupport: String, requirement: RuntimeRequirement,
                        ops: Ops) throws -> Resolution {
        if let root = env.nonEmpty(EnvKey.runtimeRoot) {
            guard let variant = RuntimeMarker.read(at: root)?.variant else { throw Failure.notARuntime(root) }
            try requireSupported(variant, source: .runtimeRoot, macOS: ops.macOS)
            return Resolution(variant: variant, source: .runtimeRoot, runtime: root, isInstalled: true)
        }
        let appId = Context.appId(env)
        var notices: [String] = []
        var picked = choices(appId: appId, game: GameState.load(appSupport: appSupport, appId: appId).variant,
                             requirement: requirement, settings: GluonSettings.load(appSupport: appSupport), env: env)
        picked.variable = variable(env: env, notices: &notices)
        notices.forEach(ops.notice)
        let (variant, source) = choose(picked, macOS: ops.macOS)
        try requireSupported(variant, source: source, macOS: ops.macOS)
        try requireSatisfied(requirement, by: variant, source: source, macOS: ops.macOS)
        let runtime = GluonLayout(appSupport: appSupport).runtimeDir(variant)
        return Resolution(variant: variant, source: source, runtime: runtime,
                          isInstalled: RuntimeMarker.read(at: runtime)?.variant == variant)
    }

    private static func requireSupported(_ variant: WineVariant, source: Source, macOS: OperatingSystemVersion) throws {
        guard variant.isSupported(on: macOS) else {
            throw Failure.needsNewerMacOS(variant, source: source, macOS: macOS.shortText)
        }
    }

    /// Throws when `choose` found no runtime that satisfies the game. The user's word is not checked: they named the
    /// runtime, and the game runs on it as they asked.
    static func requireSatisfied(_ requirement: RuntimeRequirement, by variant: WineVariant, source: Source,
                                 macOS: OperatingSystemVersion) throws {
        guard !source.isUsersWord, !variant.satisfies(requirement) else { return }
        throw Failure.noRuntimeSatisfies(requirement, variant, source: source, macOS: macOS.shortText)
    }
}
