import Foundation

/// A launch whose runtime is not installed stops before Wine: Gluon.app is what downloads runtimes (ADR 0057), so the
/// launcher records in the game's file which runtime it waits for (`GameState.pendingRuntime`) and opens the app.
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
        update(appSupport: appSupport, appId: appId, ops: ops) { $0.pendingRuntime = resolution.variant }
        ops.openGluonApp(background: false)
    }

    /// A launch that found its runtime ends a request an earlier launch recorded.
    static func clear(appSupport: String, appId: String, ops: Ops) {
        update(appSupport: appSupport, appId: appId, ops: ops) { $0.pendingRuntime = nil }
    }

    /// Changes the launcher's field only, saving the file when that changes it: the app may have saved its own
    /// fields since the launcher last read them.
    private static func update(appSupport: String, appId: String, ops: Ops, _ change: (inout GameState) -> Void) {
        guard GameState.isValid(appId: appId) else { return }
        var state = GameState.load(appSupport: appSupport, appId: appId)
        let before = state
        change(&state)
        guard state != before else { return }
        do {
            try state.save(appSupport: appSupport, appId: appId, ops: ops)
        } catch {
            ops.notice("gluon: cannot save the runtime request of app \(appId): \(error)\n")
        }
    }
}
