import GluonCore
import GluonKit

/// The words of the offer to download the runtime a game requires: for DirectX 12, or for Apple's D3DMetal, which
/// the game is set to use.
extension RuntimeOffer {
    /// The game's name, or its Steam app id when nothing names it.
    var title: String { gameName ?? L("App %@", id) }

    var heading: String {
        switch reason {
        case .needsD3DMetal: return L("%@ runs with Apple's D3DMetal", title)
        case .needsD3D12, .variantChosen: return L("%@ uses DirectX 12", title)
        }
    }

    /// Which runtime has what the game requires, and what it costs to get; `size` is nil when the catalog does not
    /// list it.
    func message(size: Int64?) -> String {
        let need: String
        switch reason {
        case .needsD3DMetal: need = L("D3DMetal is only available with %@. Download it?", variant.title)
        case .needsD3D12, .variantChosen: need = L("DirectX 12 only runs with %@ for now. Download it?", variant.title)
        }
        guard let size else { return need }
        return "\(need) (\(RuntimeSize.text(size)))"
    }

    var acceptTitle: String { L("Download") }
    var notNowTitle: String { L("Not now") }
}
