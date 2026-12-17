import Foundation
import GluonKit

/// What a request to change a game's runtime does (ADR 0057): the Home picker and the offer after a failed run both
/// ask. Each runtime keeps its own copy of the game's Windows files, so a change that moves the game to another
/// runtime is confirmed first; one that keeps it where it runs is saved at once.
public enum VariantChangeDecision: Equatable, Sendable {
    /// Nothing to do: the choice is already saved, or the runtime cannot run the game.
    case ignore
    /// Save the choice without asking.
    case apply
    /// Ask first.
    case confirm

    /// - Parameters:
    ///   - requested: the new choice; nil follows the default.
    ///   - current: the choice saved for the game.
    ///   - target: the runtime `requested` runs the game on (the default's when nil).
    ///   - effective: the runtime the game runs on now.
    ///   - allowed: whether `requested` may be chosen for this game (`WineVariant.runs`); true for nil.
    public static func decide(requested: WineVariant?, current: WineVariant?, target: WineVariant,
                              effective: WineVariant, allowed: Bool) -> VariantChangeDecision {
        guard requested != current, allowed else { return .ignore }
        return target == effective ? .apply : .confirm
    }
}
