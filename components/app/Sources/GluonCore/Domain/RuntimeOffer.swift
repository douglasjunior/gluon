import Foundation
import GluonKit

/// The offer to download the runtime a game needs, after the launcher stopped for it (`GameState.pendingRuntime`) and
/// the reason is one the user should decide: the game requires what only that runtime has (Direct3D 12, or D3DMetal
/// by name). A runtime that was simply chosen is no offer; Home shows what it waits for. Its wording is in
/// `RuntimeOffer+Presentation.swift`.
public struct RuntimeOffer: Identifiable, Equatable {
    /// The Steam app id.
    public let id: String
    /// Steam's name for the game, else the executable's; nil when neither is known.
    public let gameName: String?
    public let variant: WineVariant
    /// What the game requires of it: `needsD3D12` or `needsD3DMetal`.
    public let reason: RuntimeRequest.Reason

    public init(id: String, gameName: String?, variant: WineVariant, reason: RuntimeRequest.Reason) {
        self.id = id
        self.gameName = gameName
        self.variant = variant
        self.reason = reason
    }

    /// The offer a game's state calls for, or nil when it waits for no runtime for such a reason.
    public static func make(appId: String, state: GameState, steamName: String?) -> RuntimeOffer? {
        guard let request = state.pendingRuntime, request.reason != .variantChosen else { return nil }
        return RuntimeOffer(id: appId, gameName: RunSuggestionOffer.name(steamName: steamName, exe: state.exe),
                            variant: request.variant, reason: request.reason)
    }
}

/// What Gluon.app asks the user about a game, in a dialog: a remedy for a run that closed early, or a runtime to
/// download. The presenter shows each offer once per run of the app; a different offer for the same game is a new one.
public enum GameOffer: Equatable {
    case suggestion(RunSuggestionOffer)
    case runtime(RuntimeOffer)
    case tips(TipsOffer)

    /// The offer's game and content, so a game can hold one of each kind and a new offer for it is not taken for
    /// one already shown.
    public var key: String {
        switch self {
        case .suggestion(let offer): return "suggestion:\(offer.id):\(offer.suggestion.token)"
        case .runtime(let offer): return "runtime:\(offer.id):\(offer.variant.rawValue):\(offer.reason.rawValue)"
        case .tips(let offer): return "tips:\(offer.id):\(offer.tips.map(\.id).joined(separator: ","))"
        }
    }

    public var gameName: String? {
        switch self {
        case .suggestion(let offer): return offer.gameName
        case .runtime(let offer): return offer.gameName
        case .tips(let offer): return offer.gameName
        }
    }

    public var appId: String {
        switch self {
        case .suggestion(let offer): return offer.id
        case .runtime(let offer): return offer.id
        case .tips(let offer): return offer.id
        }
    }
}
