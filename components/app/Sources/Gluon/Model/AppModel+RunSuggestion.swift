import SwiftUI
import GluonCore
import GluonKit

/// The per-game DirectX option on Home and the offers made after a game closed early or stopped for a runtime
/// (ADR 0048, ADR 0057). A remedy has no flow of its own: accepting it makes the choice the matching Home option makes.
/// A runtime is downloaded the way Home and Settings download one.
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

    func makeSuggestionPresenter() -> GameOfferPresenter {
        let steamSupport = paths.steamSupport
        return GameOfferPresenter(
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

    /// Downloads the runtime the game needs. The request stays in the game's file until the runtime is installed, so
    /// after a download that fails the offer comes back the next time Gluon starts; meanwhile the failure shows
    /// under the runtime in Settings.
    func acceptRuntimeOffer(_ offer: RuntimeOffer) {
        closeOffer(.runtime(offer))
        Task { await downloadRuntime(offer.variant) }
    }

    /// "Not now": the game stops waiting, nothing is remembered, and the next launch asks again while it needs it.
    func declineRuntimeOffer(_ offer: RuntimeOffer) {
        closeOffer(.runtime(offer))
        guard !dryRun else {
            gameStates[offer.id]?.pendingRuntime = nil
            return
        }
        do {
            try gameStore.clearPendingRuntime(appId: offer.id)
        } catch {
            add("Could not save the answer: \(error)")
        }
        refreshGameStates()
    }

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

    private func closeOffer(_ offer: RunSuggestionOffer) { closeOffer(.suggestion(offer)) }

    /// Close or "Show log" on the program failure dialog.
    func closeProgramFailure(_ failure: ProgramFailure) { closeOffer(.programFailed(failure)) }

    private func closeOffer(_ offer: GameOffer) {
        offerQueue.removeAll { $0.key == offer.key }
        if presented == offer.presented { presented = nil }
        showNextOffer()
    }

    func queueOffer(_ offer: GameOffer) {
        if !offerQueue.contains(where: { $0.key == offer.key }) { offerQueue.append(offer) }
        showNextOffer()
    }

    /// Puts the oldest waiting offer in a dialog once no other dialog is open.
    func showNextOffer() {
        guard presented == nil, let next = offerQueue.first else { return }
        presented = next.presented
    }
}

extension GameOffer {
    /// The dialog that shows the offer.
    var presented: Presented {
        switch self {
        case .suggestion(let offer): return .runSuggestion(offer)
        case .runtime(let offer): return .runtimeOffer(offer)
        case .tips(let offer): return .gameTips(offer, .beforePlaying)
        case .programFailed(let failure): return .programFailed(failure)
        }
    }
}
