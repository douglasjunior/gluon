import Foundation

/// Shows each pending offer once per run of the app: as a notification when the system allows it, else in a window.
/// The effects are injected so the policy is testable without notifications or windows.
@MainActor
public final class DirectXOfferPresenter {
    private let store: GameStateStore
    private let steamName: (String) -> String?
    private let notify: (DirectXOffer) async -> Bool
    private let showWindow: (DirectXOffer) -> Void
    private var shown = Set<String>()

    /// - Parameters:
    ///   - notify: posts the notification with its two actions; false when it could not (permission denied, or no
    ///     app bundle to notify from).
    ///   - showWindow: the fallback for when `notify` returned false.
    public init(store: GameStateStore, steamName: @escaping (String) -> String?,
                notify: @escaping (DirectXOffer) async -> Bool, showWindow: @escaping (DirectXOffer) -> Void) {
        self.store = store
        self.steamName = steamName
        self.notify = notify
        self.showWindow = showWindow
    }

    /// Called when the app starts and whenever it comes to the front. An offer already shown stays quiet until the
    /// app runs again, whether or not it was answered.
    public func presentPending() async {
        for offer in store.pendingOffers(steamName: steamName) where shown.insert(offer.id).inserted {
            if await !notify(offer) { showWindow(offer) }
        }
    }

    /// "Use DirectX N": the game starts on its lower path from now on.
    public func accept(_ offer: DirectXOffer) throws { try store.setUseLowerDirectX(true, appId: offer.id) }

    /// "Not now": the game is not offered again.
    public func decline(_ offer: DirectXOffer) throws { try store.dismissOffer(appId: offer.id) }
}
