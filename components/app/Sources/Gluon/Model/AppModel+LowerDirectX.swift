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
            notify: { [weak self] offer in await self?.offerNotifications.deliver(offer) ?? false },
            showWindow: { [weak self] offer in self?.queueOffer(offer) })
    }

    /// Wires the notification buttons, then looks for offers the launcher left while the app was not running.
    func startOffers() {
        offerNotifications.onAnswer = { [weak self] appId, answer in self?.answerOffer(appId: appId, answer) }
        refreshOffers()
    }

    /// Run at start-up, when the app comes to the front and when the launcher opens it again after a failed run.
    func refreshOffers() {
        guard state.setupComplete else { return }
        refreshGameStates()
        Task { await offerPresenter.presentPending() }
    }

    func answerOffer(appId: String, _ answer: OfferNotifications.Answer) {
        switch answer {
        case .use: acceptOffer(appId: appId)
        case .notNow: declineOffer(appId: appId)
        case .open:
            if let offer = gameStore.pendingOffers(steamName: { _ in nil }).first(where: { $0.id == appId }) {
                queueOffer(offer)
            }
        }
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
        offerNotifications.withdraw(appId: appId)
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
