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
    /// The prefix belongs to another runtime than the program would use because the game's launch options in Steam put
    /// it there, so starting the game again changes nothing until they are removed.
    case heldByLaunchOptions(running: WineVariant)
    case start

    /// - Parameters:
    ///   - variant: the runtime the game runs on (`VariantResolver.effective`).
    ///   - installed: whether `variant`'s runtime is installed.
    ///   - prefixVariant: the variant the active prefix belongs to; nil when its marker is unreadable, which the
    ///     launcher reports itself.
    ///   - serverRunning: a Wine server is running in the prefix.
    ///   - launchOptionsVariant: the runtime the game's launch options put its last start on
    ///     (`GameStart.launchOptionsVariant`).
    public static func decide(variant: WineVariant, installed: Bool, prefixVariant: WineVariant?,
                              serverRunning: Bool, launchOptionsVariant: WineVariant?) -> ProgramStartDecision {
        guard installed else { return .needsRuntime(variant) }
        guard let prefixVariant, prefixVariant != variant else { return .start }
        if serverRunning { return .refuseWhileRunning(running: prefixVariant, wanted: variant) }
        return prefixVariant == launchOptionsVariant ? .heldByLaunchOptions(running: prefixVariant)
            : .needsGameStart(wanted: variant)
    }
}
