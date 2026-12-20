import Foundation

/// What a request to reset a game's Windows does (ADR 0070): it moves the prefix away, which a running Wine server
/// must not have under it.
public enum PrefixResetDecision: Equatable, Sendable {
    /// The game never ran: there is nothing to reset.
    case nothingToReset
    /// A Wine server runs in the prefix: the game or one of its programs is open.
    case refuseWhileRunning
    /// Ask first.
    case confirm

    public static func decide(prefixExists: Bool, serverRunning: Bool) -> PrefixResetDecision {
        guard prefixExists else { return .nothingToReset }
        return serverRunning ? .refuseWhileRunning : .confirm
    }
}
