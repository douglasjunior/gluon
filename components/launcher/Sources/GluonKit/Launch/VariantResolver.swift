import Foundation

/// The single owner of the runtime a launch runs on (ADR 0057). The first rule that applies wins: an explicit runtime
/// directory (GLUON_RUNTIME_ROOT), GLUON_VARIANT, the user's choice for the game, the game's quirk, the default chosen
/// at setup, then `WineVariant.fallback`. The quirk and the default are suggestions: one the Mac's macOS cannot run is
/// skipped. The other rules are the user's word, so a variant they name that the Mac cannot run stops the launch.
/// `choose` is the pure rule; `resolve` reads what it needs. Gluon.app asks
/// `effective` and `defaultFor` for what the launcher would pick without the two environment rules.
public enum VariantResolver {
    /// The rule that chose the variant.
    enum Source: Equatable {
        case runtimeRoot
        case variable
        case game
        case quirk
        case settings
        case fallback

        /// The rule names a variant the user asked for, which is used or refused, never replaced.
        var isUsersWord: Bool {
            switch self {
            case .runtimeRoot, .variable, .game: return true
            case .quirk, .settings, .fallback: return false
            }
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
            }
        }
    }

    /// The choices below GLUON_RUNTIME_ROOT, in the order they apply; nil where a rule chooses nothing.
    struct Choices: Equatable {
        var variable: WineVariant?
        var game: WineVariant?
        var quirk: WineVariant?
        var settings: WineVariant?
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

        var description: String {
            switch self {
            case .notARuntime(let root):
                return "\(EnvKey.runtimeRoot)=\(root) is not a Gluon runtime (no \(RuntimeMarker.variantFile) naming "
                    + "a variant)"
            case let .needsNewerMacOS(variant, source, macOS):
                return "the \(variant.rawValue) runtime (chosen by \(source.description)) needs macOS "
                    + "\(variant.minimumMacOS.shortText) or later, and this Mac has macOS \(macOS)"
            }
        }
    }

    // MARK: Pure decision

    /// The runtime a game runs on when the launcher is started without GLUON_RUNTIME_ROOT or GLUON_VARIANT: the
    /// user's choice for the game, else `defaultFor`.
    public static func effective(appId: String, game: GameState, settings: GluonSettings,
                                 macOS: OperatingSystemVersion) -> WineVariant {
        choose(choices(appId: appId, game: game, settings: settings, env: [:]), macOS: macOS).variant
    }

    /// The runtime a game follows when the user chose none for it: its quirk, else the default chosen at setup.
    public static func defaultFor(appId: String, settings: GluonSettings,
                                  macOS: OperatingSystemVersion) -> WineVariant {
        effective(appId: appId, game: GameState(), settings: settings, macOS: macOS)
    }

    /// The choices that come from the game's files and the quirk table, which `effective` and `resolve` share.
    private static func choices(appId: String, game: GameState, settings: GluonSettings,
                                env: [String: String]) -> Choices {
        Choices(game: game.variant, quirk: Quirks.variant(for: appId, env: env), settings: settings.defaultVariant)
    }

    static func choose(_ choices: Choices, macOS: OperatingSystemVersion) -> (variant: WineVariant, source: Source) {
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

    /// The runtime this launch runs on. Throws when GLUON_RUNTIME_ROOT names a directory that holds no runtime, or the user chose a variant this Mac's macOS
    /// cannot run; a
    /// variant whose runtime is not installed is a resolution with `isInstalled` false, for the caller to report.
    static func resolve(env: [String: String], appSupport: String, ops: Ops) throws -> Resolution {
        if let root = env.nonEmpty(EnvKey.runtimeRoot) {
            guard let variant = RuntimeMarker.read(at: root)?.variant else { throw Failure.notARuntime(root) }
            try requireSupported(variant, source: .runtimeRoot, macOS: ops.macOS)
            return Resolution(variant: variant, source: .runtimeRoot, runtime: root, isInstalled: true)
        }
        let appId = Context.appId(env)
        var notices: [String] = []
        var picked = choices(appId: appId, game: GameState.load(appSupport: appSupport, appId: appId),
                              settings: GluonSettings.load(appSupport: appSupport), env: env)
        picked.variable = variable(env: env, notices: &notices)
        notices.forEach(ops.notice)
        let (variant, source) = choose(picked, macOS: ops.macOS)
        try requireSupported(variant, source: source, macOS: ops.macOS)
        let runtime = GluonLayout(appSupport: appSupport).runtimeDir(variant)
        return Resolution(variant: variant, source: source, runtime: runtime,
                          isInstalled: RuntimeMarker.read(at: runtime)?.variant == variant)
    }

    private static func requireSupported(_ variant: WineVariant, source: Source, macOS: OperatingSystemVersion) throws {
        guard variant.isSupported(on: macOS) else {
            throw Failure.needsNewerMacOS(variant, source: source, macOS: macOS.shortText)
        }
    }
}
