import Foundation

/// Something the user has to do themselves for a game to work, which Gluon cannot do for them (ADR 0071). Anything
/// Gluon can do itself belongs in the game's quirk instead. The `text` is English and is also the key the app localizes
/// it by (`L`), so a tip is one entry in the quirk table and one line in the app's translations.
public struct GameTip: Equatable {
    /// Stable: a dismissal is recorded by it, so a changed text keeps it dismissed and a new tip has a new id.
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

public enum GameTips {
    /// The tips of the game with this Steam app id, in the table's order.
    public static func tips(for appId: String) -> [GameTip] { Quirks.table[appId]?.tips ?? [] }

    /// Every game's tips, for the app's check that each has a translation.
    public static var all: [GameTip] { Quirks.table.values.flatMap(\.tips) }

    /// The ids of the tips the user has not dismissed.
    static func undismissed(_ tips: [GameTip], dismissed: Set<String>) -> [String] {
        tips.map(\.id).filter { !dismissed.contains($0) }
    }

    /// At each start of the game, records the tips the user has not dismissed as pending in the game's state and has
    /// Gluon.app show them, in the background so the game's window keeps the focus. Never delays or stops the launch:
    /// it only writes a file and asks `open` to start the app, and a failure of either is a notice. Nothing when
    /// quirks are off, which switches off everything Gluon decides per game.
    static func announce(env: [String: String], appSupport: String, ops: Ops) {
        let appId = Context.appId(env)
        let tips = tips(for: appId)
        guard !Quirks.isDisabled(env: env), !tips.isEmpty else { return }
        var pending: [String] = []
        GameState.update(appSupport: appSupport, appId: appId, ops: ops) { state in
            pending = undismissed(tips, dismissed: state.dismissedTips)
            state.pendingTips = pending
        }
        if !pending.isEmpty { ops.openGluonApp(background: true) }
    }
}
