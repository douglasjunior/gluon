import Foundation

/// A game's tips (`GameTips`) reaching the user: the launcher's side, run at each start of the game (ADR 0071).
enum TipAnnouncement {
    /// Records the tips the user has not dismissed as pending in the game's state and has Gluon.app show them, in the
    /// background so the game's window keeps the focus. Never delays or stops the launch: it only writes a file and
    /// asks `open` to start the app, and a failure of either is a notice. Nothing when quirks are off, which switches
    /// off everything Gluon decides per game.
    static func announce(env: [String: String], appSupport: String, ops: Ops) {
        let appId = Context.appId(env)
        let tips = GameTips.tips(for: appId)
        guard !Quirks.isDisabled(env: env), !tips.isEmpty else { return }
        let dismissed = GameState.load(appSupport: appSupport, appId: appId).dismissedTips
        let pending = GameTips.undismissedIds(tips, dismissed: dismissed)
        GameState.update(appSupport: appSupport, appId: appId, ops: ops) { $0.pendingTips = pending }
        if !pending.isEmpty { ops.openGluonApp(background: true) }
    }
}
