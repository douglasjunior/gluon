import Foundation

/// Automatic D3D12 routing: a game `D3D12Detector` takes for a D3D12 title gets D3DMetal's dxgi/d3d11. The detector
/// reads the game's own launch arguments first and the install's files otherwise. It runs after the per-game table
/// (`Quirks`), so an exported or table-set GLUON_D3D11 always wins. `decide` is the one place that says what a game
/// requires of its runtime (`Outcome.requirement`); it needs no runtime, so the launcher asks it before choosing one
/// (`VariantResolver`). What runs beside the game is not routed from its own command line: it takes what the game's
/// last start recorded (`follow`). `apply` then sets the variable for what `decide` or `follow` routed.
enum D3D12Routing {
    enum Outcome: Equatable {
        /// Detection did not run (opted out, GLUON_D3D11 names another backend, no program) or found nothing, or the
        /// game's arguments ask for Direct3D 11.
        case notRouted
        /// The detector found Direct3D 12; `apply` sends the game to D3DMetal on a runtime that has it.
        case routed(D3D12Detector.Finding)
        /// GLUON_D3D11 already names D3DMetal, set by the per-game table or by the user: whoever set it decided the
        /// game needs it, and nothing is left to detect.
        case preset
        /// What the game's last start decided, for what runs beside the game.
        case recorded(RuntimeRequirement, usesD3DMetal: Bool)

        /// What the game requires of its runtime: a run that asks for Direct3D 12 needs a backend for it, and Direct3D
        /// 12 files in the install require nothing, since such a game may run another version (ADR 0057). A preset
        /// game was sent to D3DMetal by name and needs it.
        var requirement: RuntimeRequirement {
            switch self {
            case .notRouted: return .none
            case .routed(let finding): return finding.requiresDirect3D12 ? .direct3D12 : .none
            case .preset: return .d3dMetal
            case .recorded(let requirement, _): return requirement
            }
        }

        /// The game is sent to D3DMetal on a runtime that has it.
        var usesD3DMetal: Bool {
            switch self {
            case .notRouted: return false
            case .routed, .preset: return true
            case .recorded(_, let usesD3DMetal): return usesD3DMetal
            }
        }
    }

    /// Whether nothing has decided the D3D10/11 backend yet: quirks are not switched off and GLUON_D3D11 is unset.
    static func isUndecided(env: [String: String]) -> Bool {
        !Quirks.isDisabled(env: env) && env.nonEmpty(EnvKey.d3d11) == nil
    }

    /// The notice for a routed game.
    static func notice(reason: String) -> String {
        "gluon: D3D12 title detected (\(reason)), using D3DMetal dxgi\n"
    }

    /// What the game needs, from the environment as the launcher received it, the program and its arguments. The
    /// per-game table's defaults count as set, as `EnvBuilder` applies them before `apply`. `cacheDir` holds the
    /// detector's cache.
    static func decide(env: [String: String], args: [String], cacheDir: String, ops: Ops) -> Outcome {
        let decided = tableDefaults(env)
        if isPreset(decided) { return .preset }
        guard isUndecided(env: decided), let program = args.first else { return .notRouted }
        let finding = D3D12Detector.finding(cacheDir: cacheDir, env: env, program: program,
                                            arguments: args.dropFirst(), ops: ops)
        return finding.map(Outcome.routed) ?? .notRouted
    }

    /// The outcome for what runs beside `game`: what its last start recorded. A requirement always came with a
    /// routing to D3DMetal or to a runtime that has it, so it stands for that where none is recorded. With nothing
    /// required and no start recorded, only what needs no command line decides: GLUON_D3D11 as the per-game table or
    /// the environment sets it.
    static func follow(_ game: GameState, env: [String: String]) -> Outcome {
        if game.usesD3DMetal == nil, game.requirement == .none, isPreset(tableDefaults(env)) { return .preset }
        return .recorded(game.requirement, usesD3DMetal: game.usesD3DMetal ?? (game.requirement != .none))
    }

    private static func tableDefaults(_ env: [String: String]) -> [String: String] {
        var decided = env
        Quirks.applyDefaults(env: &decided)
        return decided
    }

    private static func isPreset(_ env: [String: String]) -> Bool {
        env.nonEmpty(EnvKey.d3d11).flatMap { Backend(rawValue: $0.lowercased()) } == .d3dmetal
    }

    /// Sends a routed game to D3DMetal on a runtime that has it. Elsewhere the game keeps the runtime's own backends,
    /// with no notice, as a run there is not a D3DMetal run.
    static func apply(_ outcome: Outcome, variant: WineVariant, env: inout [String: String], ops: Ops) {
        guard outcome.usesD3DMetal, variant.supportsD3DMetal else { return }
        switch outcome {
        case .routed(let finding):
            ops.notice(notice(reason: finding.reason))
        case .recorded:
            // GLUON_D3D11 set here already (the per-game table) wins, as it does for the game.
            guard env.nonEmpty(EnvKey.d3d11) == nil else { return }
            ops.notice("gluon: using D3DMetal dxgi, as the game's last start did\n")
        case .notRouted, .preset:
            return
        }
        env[EnvKey.d3d11] = Backend.d3dmetal.rawValue
    }
}
