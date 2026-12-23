import GluonCore
import GluonKit

/// A game's tips (`GameTip`): the dialog at its first start and the card's "Show tips".
extension AppModel {
    /// "Got it, don't show again": the tips are dismissed for good.
    func dismissTips(_ offer: TipsOffer) {
        closeOffer(.tips(offer))
        let ids = offer.tips.map(\.id)
        guard !dryRun else {
            gameStates[offer.id]?.dismissTips(ids)
            return
        }
        do {
            try gameStore.dismissTips(ids, appId: offer.id)
        } catch {
            add("Could not save the answer: \(error)")
        }
        refreshGameStates()
    }

    /// Every tip of the game, dismissed or not.
    func tips(for appId: String) -> [GameTip] { GameTips.tips(for: appId) }

    /// The card's "Show tips".
    func showTips(appId: String, gameName: String) {
        let offer = TipsOffer(id: appId, gameName: gameName, tips: tips(for: appId))
        presented = .gameTips(offer, .reference)
    }

    /// Closing the sheet any other way keeps the tips pending: they come back the next time the app runs.
    func closeTips(_ offer: TipsOffer) { closeOffer(.tips(offer)) }
}
