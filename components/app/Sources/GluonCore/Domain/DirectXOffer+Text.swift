import GluonKit

/// The words of the offer in its dialog, and of the Home switch it points to.
extension DirectXOffer {
    public var message: String {
        L("%@ closed with an error in DirectX %lld. It also supports DirectX %lld.",
          gameName, failed.rawValue, lower.rawValue)
    }

    public var useTitle: String { L("Use DirectX %lld", lower.rawValue) }

    public var notNowTitle: String { L("Not now") }

    /// The label of the per-game switch on Home. The dialog quotes it, so both come from here.
    public static func switchTitle(lower: DirectXVersion) -> String {
        L("Use DirectX %lld for this game", lower.rawValue)
    }

    /// Tells how to undo the answer, whichever it was.
    public var undoHint: String {
        L("You can change this later on the Home screen, in the game's card: \"%@\".", Self.switchTitle(lower: lower))
    }
}
