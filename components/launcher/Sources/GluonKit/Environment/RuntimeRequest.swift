/// A runtime the launcher stopped for because it is not installed, kept in `GameState` until Gluon.app has downloaded it
/// or the user declined (ADR 0057). The reason lets the app word its offer.
public struct RuntimeRequest: Codable, Equatable {
    public enum Reason: String, Codable {
        /// The runtime is the one the user, a quirk or the setup default chose for the game.
        case variantChosen
        /// The game uses Direct3D 12, and this runtime has a backend for it while the one that was chosen has none.
        case needsD3D12
        /// The game is set to D3DMetal, which this runtime has and the one that was chosen does not.
        case needsD3DMetal

        /// Why the launcher wants a runtime that `requirement` made it pick in place of the chosen one.
        init(replacingFor requirement: RuntimeRequirement) {
            switch requirement {
            case .none: self = .variantChosen
            case .direct3D12: self = .needsD3D12
            case .d3dMetal: self = .needsD3DMetal
            }
        }
    }

    public var variant: WineVariant
    public var reason: Reason

    public init(variant: WineVariant, reason: Reason) {
        self.variant = variant
        self.reason = reason
    }
}
