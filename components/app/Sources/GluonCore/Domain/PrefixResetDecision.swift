import Foundation

/// What a request to reset a game's Windows does (ADR 0070): it moves the prefix away, which a running Wine server
/// or a program about to start one must not have under it.
public enum PrefixResetDecision: Equatable, Sendable {
    /// The game never ran: there is nothing to reset.
    case nothingToReset
    /// The game or one of its programs is open: a Wine server runs in the prefix, or Gluon.app opened a program of the
    /// game that has not ended.
    case refuseWhileRunning
    /// Ask first.
    case confirm

    public static func decide(prefixExists: Bool, serverRunning: Bool, programOpen: Bool) -> PrefixResetDecision {
        guard prefixExists else { return .nothingToReset }
        return serverRunning || programOpen ? .refuseWhileRunning : .confirm
    }
}
