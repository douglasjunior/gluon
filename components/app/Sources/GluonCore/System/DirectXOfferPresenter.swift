import Foundation

/// Shows each pending offer once per run of the app, always in a dialog (ADR 0048). The effects are injected so the
/// policy is testable without windows.
@MainActor
public final class DirectXOfferPresenter {
    private let store: GameStateStore
    private let steamName: (String) -> String?
    private let show: (DirectXOffer) -> Void
    private let activate: () -> Void
    private var shown = Set<String>()

    /// - Parameters:
    ///   - show: puts the offer in a dialog, queued behind any dialog already open.
    ///   - activate: brings the app to the front; run once per call that shows something, because the launcher opens
    ///     the app in the background and a dialog nobody sees is no offer.
    public init(store: GameStateStore, steamName: @escaping (String) -> String?,
                show: @escaping (DirectXOffer) -> Void, activate: @escaping () -> Void) {
        self.store = store
        self.steamName = steamName
        self.show = show
        self.activate = activate
    }

    /// Called when the app starts and whenever it comes to the front. An offer already shown stays quiet until the
    /// app runs again, whether or not it was answered.
    public func presentPending() {
        let fresh = store.pendingOffers(steamName: steamName).filter { shown.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        fresh.forEach(show)
        activate()
    }

    /// "Use DirectX N": the game starts on its lower path from now on.
    public func accept(appId: String) throws { try store.setUseLowerDirectX(true, appId: appId) }

    /// "Not now": the game is not offered again.
    public func decline(appId: String) throws { try store.dismissOffer(appId: appId) }
}
