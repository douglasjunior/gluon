import GluonCore
import GluonKit

/// The words of the offer in its dialog, and of the Home switch it points to.
extension DirectXOffer {
    /// The game's name, or its Steam app id when nothing names it.
    var title: String { gameName ?? L("App %@", id) }

    var message: String { L("%@ closed early. It also supports DirectX %lld.", title, lower.rawValue) }

    var useTitle: String { L("Use DirectX %lld", lower.rawValue) }

    var notNowTitle: String { L("Not now") }

    /// The label of the per-game switch on Home. The dialog quotes it, so both come from here.
    static func switchTitle(lower: DirectXVersion) -> String { L("Use DirectX %lld for this game", lower.rawValue) }

    /// Tells how to undo the answer, whichever it was.
    var undoHint: String {
        L("You can change this later on the Home screen, in the game's card: \"%@\".", Self.switchTitle(lower: lower))
    }
}
