import GluonCore
import GluonKit

/// The words of the offer to download the runtime a game needs for DirectX 12.
extension RuntimeOffer {
    /// The game's name, or its Steam app id when nothing names it.
    var title: String { gameName ?? L("App %@", id) }

    var heading: String { L("%@ uses DirectX 12", title) }

    /// Which runtime has DirectX 12, and what it costs to get; `size` is nil when the catalog does not list it.
    func message(size: Int64?) -> String {
        guard let size else { return L("DirectX 12 only runs with %@ for now. Download it?", variant.title) }
        return L("DirectX 12 only runs with %@ for now. Download it? (%@)", variant.title, RuntimeSize.text(size))
    }

    var acceptTitle: String { L("Download") }
    var notNowTitle: String { L("Not now") }
}
