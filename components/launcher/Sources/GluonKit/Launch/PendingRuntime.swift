import Foundation

/// A launch whose runtime is not installed stops before Wine: Gluon.app is what downloads runtimes (ADR 0057), so the
/// launcher records in the game's file which runtime it waits for and why (`GameState.pendingRuntime`) and opens the app.
/// Neither step throws: the launch fails either way, and the message says what to do.
enum PendingRuntime {
    static func message(_ resolution: VariantResolver.Resolution) -> String {
        "gluon: the \(resolution.variant.rawValue) runtime (chosen by \(resolution.source.description)) is not "
            + "installed in \(resolution.runtime); open Gluon.app to download it\n"
    }

    /// Reports the missing runtime, records it for the game when the launch is one (`appId`), and opens Gluon.app in
    /// front, since the game will not start until the user acts.
    static func stop(_ resolution: VariantResolver.Resolution, appSupport: String, appId: String, ops: Ops) {
        ops.fatal(message(resolution))
        GameState.update(appSupport: appSupport, appId: appId, ops: ops) {
            $0.pendingRuntime = RuntimeRequest(variant: resolution.variant, reason: resolution.source.pendingReason)
        }
        ops.openGluonApp(background: false)
    }

    /// A launch that found its runtime ends a request an earlier launch recorded.
    static func clear(appSupport: String, appId: String, ops: Ops) {
        GameState.update(appSupport: appSupport, appId: appId, ops: ops) { $0.pendingRuntime = nil }
    }
}
