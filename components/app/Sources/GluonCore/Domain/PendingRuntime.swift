import Foundation
import GluonKit

/// A runtime the launcher stopped games for because it is not installed and it is the one chosen for them
/// (`RuntimeRequest.Reason.variantChosen`), with those games. Home shows one card per runtime; a runtime a game needs
/// for what it requires is a `RuntimeOffer` instead.
public struct PendingRuntime: Identifiable, Equatable, Sendable {
    public var variant: WineVariant
    /// The games that wait for it, by Steam app id in ascending order.
    public var appIds: [String]
    public var id: WineVariant { variant }

    public init(variant: WineVariant, appIds: [String]) {
        self.variant = variant
        self.appIds = appIds
    }

    /// The cards for the games' states, in the order of `WineVariant.allCases`.
    public static func cards(for states: [String: GameState]) -> [PendingRuntime] {
        var byVariant: [WineVariant: [String]] = [:]
        for (appId, state) in states.sorted(by: { $0.key < $1.key }) {
            guard let request = state.pendingRuntime, request.reason == .variantChosen else { continue }
            byVariant[request.variant, default: []].append(appId)
        }
        return WineVariant.allCases.compactMap { variant in
            byVariant[variant].map { PendingRuntime(variant: variant, appIds: $0) }
        }
    }
}
