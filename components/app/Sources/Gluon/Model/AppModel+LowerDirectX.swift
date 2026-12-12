import SwiftUI
import GluonCore
import GluonKit

/// The lower DirectX path of games that ship more than one: the per-game option on Home and the offer after a game
/// closed with an error (ADR 0048).
extension AppModel {
    private var gameStore: GameStateStore { GameStateStore(paths: paths) }

    func refreshGameStates() { gameStates = gameStore.all() }

    /// The per-game switch on Home.
    func setLowerDirectX(_ on: Bool, for game: GameEntry) {
        guard var state = gameStates[game.id] else { return }
        state.useLowerDirectX = on
        state.suggestionPending = false
        gameStates[game.id] = state
        guard !dryRun else { return }
        do {
            try gameStore.setUseLowerDirectX(on, appId: game.id)
        } catch {
            add("Could not save the DirectX choice: \(error)")
        }
    }

    // MARK: Offers

    func makeOfferPresenter() -> DirectXOfferPresenter {
        let steamSupport = paths.steamSupport
        return DirectXOfferPresenter(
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
        offerPresenter.presentPending()
    }

    func acceptOffer(appId: String) {
        closeOffer(appId: appId)
        guard !dryRun else { return }
        do { try offerPresenter.accept(appId: appId) } catch { add("Could not save the DirectX choice: \(error)") }
        refreshGameStates()
    }

    func declineOffer(appId: String) {
        closeOffer(appId: appId)
        guard !dryRun else { return }
        do { try offerPresenter.decline(appId: appId) } catch { add("Could not save the answer: \(error)") }
        refreshGameStates()
    }

    private func closeOffer(appId: String) {
        offerQueue.removeAll { $0.id == appId }
        if case .directXOffer(let shown)? = presented, shown.id == appId { presented = nil }
        showNextOffer()
    }

    private func queueOffer(_ offer: DirectXOffer) {
        if !offerQueue.contains(where: { $0.id == offer.id }) { offerQueue.append(offer) }
        showNextOffer()
    }

    /// Puts the oldest waiting offer in a dialog once no other dialog is open.
    func showNextOffer() {
        guard presented == nil, let next = offerQueue.first else { return }
        presented = .directXOffer(next)
    }
}
