import Foundation
import GluonKit

/// What opening a program in a game's Windows does first (ADR 0069), decided from facts the model gathers.
public enum ProgramStartDecision: Equatable, Sendable {
    /// The runtime the game runs on is not installed: offer its download.
    case needsRuntime(WineVariant)
    /// A Wine server of this prefix runs on `running`, another runtime than the one the program would use; starting
    /// it would swap the prefix under that server (`PrefixSlots`).
    case refuseWhileRunning(running: WineVariant, wanted: WineVariant)
    /// The prefix belongs to another runtime than `wanted`. Only a start of the game switches it: a program never
    /// does.
    case needsGameStart(wanted: WineVariant)
    case start

    /// - Parameters:
    ///   - variant: the runtime the game runs on (`VariantResolver.effective`).
    ///   - installed: whether `variant`'s runtime is installed.
    ///   - prefixVariant: the variant the active prefix belongs to; nil when its marker is unreadable, which the
    ///     launcher reports itself.
    ///   - serverRunning: a Wine server is running in the prefix.
    public static func decide(variant: WineVariant, installed: Bool, prefixVariant: WineVariant?,
                              serverRunning: Bool) -> ProgramStartDecision {
        guard installed else { return .needsRuntime(variant) }
        guard let prefixVariant, prefixVariant != variant else { return .start }
        return serverRunning ? .refuseWhileRunning(running: prefixVariant, wanted: variant)
            : .needsGameStart(wanted: variant)
    }
}
