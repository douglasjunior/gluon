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
    static var all: [GameTip] { Quirks.table.values.flatMap(\.tips) }

    /// The ids of those of `tips` the user has not dismissed.
    static func undismissedIds(_ tips: [GameTip], dismissed: Set<String>) -> [String] {
        tips.map(\.id).filter { !dismissed.contains($0) }
    }
}
