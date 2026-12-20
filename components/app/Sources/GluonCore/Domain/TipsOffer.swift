import Foundation
import GluonKit

/// The tips a game's start left for the user (`GameState.pendingTips`), to show before they play (ADR 0071). It is
/// shown once per run of the app like the other offers (`GameOfferPresenter`), and again at the next start of the game
/// until the user dismisses it.
public struct TipsOffer: Identifiable, Equatable {
    /// The Steam app id.
    public let id: String
    public let gameName: String
    /// The tips still pending, in the table's order; their text is English, and the app localizes it.
    public let tips: [GameTip]

    public init(id: String, gameName: String, tips: [GameTip]) {
        self.id = id
        self.gameName = gameName
        self.tips = tips
    }

    /// The offer a game's state calls for, or nil when none of its pending tips is one of the game's tips the user
    /// has not dismissed (a tip removed from the table, or dismissed in the meantime, is not shown).
    public static func make(appId: String, state: GameState, steamName: String?) -> TipsOffer? {
        let tips = GameTips.tips(for: appId).filter {
            state.pendingTips.contains($0.id) && !state.dismissedTips.contains($0.id)
        }
        guard !tips.isEmpty else { return nil }
        return TipsOffer(id: appId, gameName: RunSuggestionOffer.name(steamName: steamName, exe: state.exe) ?? appId,
                         tips: tips)
    }
}
