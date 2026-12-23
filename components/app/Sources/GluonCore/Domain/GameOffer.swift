import Foundation

/// What Gluon.app has to ask or tell the user about a game, in a dialog that waits until no other is open: a remedy
/// for a run that closed early, a runtime to download, tips, or a program that did not open. The presenter shows each
/// offer it reads from the game files once per run of the app; a different offer for the same game is a new one.
public enum GameOffer: Equatable {
    case suggestion(RunSuggestionOffer)
    case runtime(RuntimeOffer)
    case tips(TipsOffer)
    case programFailed(ProgramFailure)

    /// The offer's game and content, so a game can hold one of each kind and a new offer for it is not taken for
    /// one already shown.
    public var key: String {
        switch self {
        case .suggestion(let offer): return "suggestion:\(offer.id):\(offer.suggestion.token)"
        case .runtime(let offer): return "runtime:\(offer.id):\(offer.variant.rawValue):\(offer.reason.rawValue)"
        case .tips(let offer): return "tips:\(offer.id):\(offer.tips.map(\.id).joined(separator: ","))"
        case .programFailed(let failure): return "program:\(failure.appId):\(failure.programTitle)"
        }
    }

    public var gameName: String? {
        switch self {
        case .suggestion(let offer): return offer.gameName
        case .runtime(let offer): return offer.gameName
        case .tips(let offer): return offer.gameName
        case .programFailed: return nil
        }
    }

    public var appId: String {
        switch self {
        case .suggestion(let offer): return offer.id
        case .runtime(let offer): return offer.id
        case .tips(let offer): return offer.id
        case .programFailed(let failure): return failure.appId
        }
    }
}
