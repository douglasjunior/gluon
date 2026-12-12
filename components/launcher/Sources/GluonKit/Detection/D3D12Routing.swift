import Foundation

/// Automatic D3D12 routing: a game `D3D12Detector` takes for a D3D12 title gets D3DMetal's dxgi/d3d11. It runs after
/// the per-game table (`Quirks`), so an exported or table-set GLUON_D3D11 always wins. `shouldDetect` is the pure rule;
/// `apply` runs the detector and sets the variable.
enum D3D12Routing {
    enum Outcome: Equatable {
        /// Detection did not run (opted out, GLUON_D3D11 already set, no program on disk) or found nothing.
        case notRouted
        /// The game was sent to D3DMetal; `reason` is what the detector saw.
        case routed(reason: String)
    }

    /// Whether detection should run: quirks are not switched off, GLUON_D3D11 is still unset and `program` exists.
    static func shouldDetect(env: [String: String], programExists: Bool) -> Bool {
        !Quirks.isDisabled(env: env) && env.nonEmpty(EnvKey.d3d11) == nil && programExists
    }

    /// The notice for a routed game.
    static func notice(reason: String) -> String {
        "gluon: D3D12 title detected (\(reason)), using D3DMetal dxgi\n"
    }

    @discardableResult
    static func apply(ctx: Context, env: inout [String: String], program: String?, ops: Ops) -> Outcome {
        guard let program, shouldDetect(env: env, programExists: FileSystem.isFile(program)) else { return .notRouted }
        let reason = D3D12Detector.detect(ctx: ctx, env: env, exe: program, ops: ops)
        if reason.isEmpty { return .notRouted }
        env[EnvKey.d3d11] = Backend.d3dmetal.rawValue
        ops.notice(notice(reason: reason))
        return .routed(reason: reason)
    }
}
