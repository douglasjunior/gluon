import Foundation

/// Automatic D3D12 routing: a game `D3D12Detector` takes for a D3D12 title gets D3DMetal's dxgi/d3d11. The detector
/// reads the game's own launch arguments first and the install's files otherwise. It runs after the per-game table
/// (`Quirks`), so an exported or table-set GLUON_D3D11 always wins. `shouldDetect` is the pure rule; `apply` runs the
/// detector and sets the variable.
enum D3D12Routing {
    enum Outcome: Equatable {
        /// Detection did not run (opted out, GLUON_D3D11 already set, no program) or found nothing, or the game's
        /// arguments ask for Direct3D 11.
        case notRouted
        /// The game was sent to D3DMetal; `reason` is what the detector saw (a file name, or the launch argument).
        case routed(reason: String)
    }

    /// Whether detection should run: quirks are not switched off, GLUON_D3D11 is still unset and there is a program.
    static func shouldDetect(env: [String: String], hasProgram: Bool) -> Bool {
        !Quirks.isDisabled(env: env) && env.nonEmpty(EnvKey.d3d11) == nil && hasProgram
    }

    /// The notice for a routed game.
    static func notice(reason: String) -> String {
        "gluon: D3D12 title detected (\(reason)), using D3DMetal dxgi\n"
    }

    @discardableResult
    static func apply(ctx: Context, env: inout [String: String], args: [String], ops: Ops) -> Outcome {
        guard shouldDetect(env: env, hasProgram: !args.isEmpty) else { return .notRouted }
        let reason = D3D12Detector.reason(ctx: ctx, env: env, args: args, ops: ops)
        if reason.isEmpty { return .notRouted }
        env[EnvKey.d3d11] = Backend.d3dmetal.rawValue
        ops.notice(notice(reason: reason))
        return .routed(reason: reason)
    }
}
