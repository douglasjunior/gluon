/// A runtime the launcher stopped for because it is not installed, kept in `GameState` until Gluon.app has downloaded it
/// or the user declined (ADR 0057). The reason lets the app word its offer.
public struct RuntimeRequest: Codable, Equatable {
    public enum Reason: String, Codable {
        /// The runtime is the one the user, a quirk or the setup default chose for the game.
        case variantChosen
        /// The game needs Direct3D 12, which only this runtime has, so it replaced the one that was chosen.
        case needsD3D12
    }

    public var variant: WineVariant
    public var reason: Reason

    public init(variant: WineVariant, reason: Reason) {
        self.variant = variant
        self.reason = reason
    }

    private enum CodingKeys: String, CodingKey { case variant, reason }

    /// A request without a runtime this Gluon knows is dropped by `GameState`. A reason it does not know (a newer
    /// Gluon's) is the plain request, which the app words without claiming a cause.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        variant = try values.decode(WineVariant.self, forKey: .variant)
        reason = ((try? values.decodeIfPresent(Reason.self, forKey: .reason)) ?? nil) ?? .variantChosen
    }
}
