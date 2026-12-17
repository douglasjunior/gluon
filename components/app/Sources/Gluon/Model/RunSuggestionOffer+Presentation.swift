import GluonCore
import GluonKit

/// The words of an offer in its dialog, and of the Home options it points to.
extension RunSuggestionOffer {
    /// The game's name, or its Steam app id when nothing names it.
    var title: String { gameName ?? L("App %@", id) }

    /// The dialog's title: the question, so the body need not repeat the game's name.
    var heading: String {
        switch suggestion {
        case .lowerDirectX(let lower): return L("Try %@ with DirectX %lld?", title, lower.rawValue)
        case .variant(let variant): return L("Try %@ with %@?", title, variant.title)
        }
    }

    /// What happened to the game.
    var message: String {
        switch suggestion {
        case .lowerDirectX(let lower): return L("It closed early. It also supports DirectX %lld.", lower.rawValue)
        case .variant: return L("It closed right after starting.")
        }
    }

    /// Why the remedy may help.
    var reason: String {
        switch suggestion {
        case .lowerDirectX: return L("Gluon can start this game in the lower DirectX from now on.")
        case .variant(let variant): return variant.suggestionReason
        }
    }

    var acceptTitle: String {
        switch suggestion {
        case .lowerDirectX(let lower): return L("Use DirectX %lld", lower.rawValue)
        case .variant(let variant): return L("Use %@", variant.title)
        }
    }

    var notNowTitle: String { L("Not now") }

    /// The label of the per-game switch on Home. The dialog quotes it, so both come from here.
    static func switchTitle(lower: DirectXVersion) -> String { L("Use DirectX %lld for this game", lower.rawValue) }

    /// Tells how to undo the answer, whichever it was, by naming the Home option that holds it.
    var undoHint: String {
        let option: String
        switch suggestion {
        case .lowerDirectX(let lower): option = Self.switchTitle(lower: lower)
        case .variant: option = L("Runs with")
        }
        return L("You can change this later on the Home screen, in the game's card: \"%@\".", option)
    }
}

extension WineVariant {
    /// Why a game that closed early may run on this runtime when it did not on the other.
    fileprivate var suggestionReason: String {
        switch self {
        case .cx: return L("Some games run better with Rosetta.")
        case .arm64: return L("Some games, such as ones whose DRM needs x86 debug registers, only run on ARM native.")
        }
    }
}
