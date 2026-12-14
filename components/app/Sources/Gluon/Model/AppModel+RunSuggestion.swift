import SwiftUI
import GluonCore
import GluonKit

/// The per-game DirectX option on Home and the offers made after a game closed early (ADR 0048, ADR 0057). An offer
/// has no flow of its own: accepting it makes the choice the matching Home option makes.
extension AppModel {
    var gameStore: GameStateStore { GameStateStore(paths: paths) }

    func refreshGameStates() { gameStates = gameStore.all() }

    /// The per-game switch on Home.
    func setLowerDirectX(_ on: Bool, appId: String) {
        guard !dryRun else {
            gameStates[appId]?.chooseLowerDirectX(on)
            return
        }
        do {
            try gameStore.setUseLowerDirectX(on, appId: appId)
        } catch {
            add("Could not save the DirectX choice: \(error)")
        }
        refreshGameStates()
    }

    // MARK: Offers

    func makeSuggestionPresenter() -> RunSuggestionPresenter {
        let steamSupport = paths.steamSupport
        return RunSuggestionPresenter(
            store: gameStore,
            steamName: { id in SteamLibrary(steamSupport: steamSupport).games().first { $0.id == id }?.name },
            show: { [weak self] offer in self?.queueOffer(offer) },
            // `open -g` leaves Gluon behind the game's window; the standard AppKit call brings it forward.
            activate: { NSApp.activate(ignoringOtherApps: true) })
    }

    /// Looks for offers the launcher left while the app was not running.
    func startOffers() { refreshOffers() }

    /// Run at start-up, when the app comes to the front and when the launcher opens it again after a failed run.
    func refreshOffers() {
        guard state.setupComplete else { return }
        refreshGameStates()
        suggestionPresenter.presentPending()
    }

    /// The same choice as the Home option: the lower DirectX switch, or the runtime picker with its confirmation.
    func acceptOffer(_ offer: RunSuggestionOffer) {
        closeOffer(offer)
        switch offer.suggestion {
        case .lowerDirectX: setLowerDirectX(true, appId: offer.id)
        case .variant(let variant): requestVariant(variant, appId: offer.id, gameName: offer.title)
        }
    }

    func declineOffer(_ offer: RunSuggestionOffer) {
        closeOffer(offer)
        guard !dryRun else {
            gameStates[offer.id]?.dismiss(offer.suggestion)
            return
        }
        do {
            try gameStore.dismiss(offer.suggestion, appId: offer.id)
        } catch {
            add("Could not save the answer: \(error)")
        }
        refreshGameStates()
    }

    private func closeOffer(_ offer: RunSuggestionOffer) {
        offerQueue.removeAll { $0.id == offer.id }
        if case .runSuggestion(let shown)? = presented, shown.id == offer.id { presented = nil }
        showNextOffer()
    }

    private func queueOffer(_ offer: RunSuggestionOffer) {
        if !offerQueue.contains(where: { $0.id == offer.id }) { offerQueue.append(offer) }
        showNextOffer()
    }

    /// Puts the oldest waiting offer in a dialog once no other dialog is open.
    func showNextOffer() {
        guard presented == nil, let next = offerQueue.first else { return }
        presented = .runSuggestion(next)
    }
}
