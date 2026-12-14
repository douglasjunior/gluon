import Foundation

/// Automatic D3D12 routing: a game `D3D12Detector` takes for a D3D12 title gets D3DMetal's dxgi/d3d11. The detector
/// reads the game's own launch arguments first and the install's files otherwise. It runs after the per-game table
/// (`Quirks`), so an exported or table-set GLUON_D3D11 always wins. `decide` is the one place that says what a game
/// requires of its runtime (`Outcome.requirement`); it needs no runtime, so the launcher asks it before choosing one
/// (`VariantResolver`). `apply` then sets the variable for the game `decide` routed.
enum D3D12Routing {
    enum Outcome: Equatable {
        /// Detection did not run (opted out, GLUON_D3D11 names another backend, no program) or found nothing, or the
        /// game's arguments ask for Direct3D 11.
        case notRouted
        /// The game was sent to D3DMetal; `reason` is what the detector saw (a file name, or the launch argument).
        case routed(reason: String)
        /// GLUON_D3D11 already names D3DMetal, set by the per-game table or by the user: whoever set it decided the
        /// game needs it, and nothing is left to detect.
        case preset

        /// What the game requires of its runtime: a routed game is a Direct3D 12 game and needs any backend for it;
        /// a preset one was sent to D3DMetal by name and needs D3DMetal itself.
        var requirement: RuntimeRequirement {
            switch self {
            case .notRouted: return .none
            case .routed: return .direct3D12
            case .preset: return .d3dMetal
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
        var decided = env
        Quirks.applyDefaults(env: &decided)
        if let raw = decided.nonEmpty(EnvKey.d3d11), Backend(rawValue: raw.lowercased()) == .d3dmetal { return .preset }
        guard isUndecided(env: decided), let program = args.first else { return .notRouted }
        let reason = D3D12Detector.reason(cacheDir: cacheDir, env: env, program: program,
                                          arguments: args.dropFirst(), ops: ops)
        return reason.isEmpty ? .notRouted : .routed(reason: reason)
    }

    /// Sends a routed game to D3DMetal.
    static func apply(_ outcome: Outcome, env: inout [String: String], ops: Ops) {
        guard case .routed(let reason) = outcome else { return }
        env[EnvKey.d3d11] = Backend.d3dmetal.rawValue
        ops.notice(notice(reason: reason))
    }
}
