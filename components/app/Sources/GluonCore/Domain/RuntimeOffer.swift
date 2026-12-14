import Foundation
import GluonKit

/// The offer to download the runtime a game needs, after the launcher stopped for it (`GameState.pendingRuntime`) and
/// the reason is one the user should decide: the game needs Direct3D 12, which only that runtime has. A runtime that
/// was simply chosen is no offer; Home shows what it waits for. Its wording is in `RuntimeOffer+Presentation.swift`.
public struct RuntimeOffer: Identifiable, Equatable {
    /// The Steam app id.
    public let id: String
    /// Steam's name for the game, else the executable's; nil when neither is known.
    public let gameName: String?
    public let variant: WineVariant

    public init(id: String, gameName: String?, variant: WineVariant) {
        self.id = id
        self.gameName = gameName
        self.variant = variant
    }

    /// The offer a game's state calls for, or nil when it waits for no runtime for that reason.
    public static func make(appId: String, state: GameState, steamName: String?) -> RuntimeOffer? {
        guard let request = state.pendingRuntime, request.reason == .needsD3D12 else { return nil }
        return RuntimeOffer(id: appId, gameName: RunSuggestionOffer.name(steamName: steamName, exe: state.exe),
                            variant: request.variant)
    }
}

/// What Gluon.app asks the user about a game, in a dialog: a remedy for a run that closed early, or a runtime to
/// download. The presenter shows each once per run of the app.
public enum GameOffer: Equatable {
    case suggestion(RunSuggestionOffer)
    case runtime(RuntimeOffer)

    /// One offer per game and kind, so a game can hold both.
    public var key: String {
        switch self {
        case .suggestion(let offer): return "suggestion:" + offer.id
        case .runtime(let offer): return "runtime:" + offer.id
        }
    }

    public var gameName: String? {
        switch self {
        case .suggestion(let offer): return offer.gameName
        case .runtime(let offer): return offer.gameName
        }
    }

    public var appId: String {
        switch self {
        case .suggestion(let offer): return offer.id
        case .runtime(let offer): return offer.id
        }
    }
}
