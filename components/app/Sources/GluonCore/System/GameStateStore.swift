import Foundation
import GluonKit

/// The per-game files (`GameState`) as the app uses them: all of them, the offers waiting in them, and the user's
/// answers. Reading and writing a file is `GameState`'s (the launcher writes them too), so every answer loads the
/// file first and changes only the fields it owns.
public struct GameStateStore {
    public var paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    private var appSupport: String { paths.appSupport.path }

    /// Every game with a state file, by app id.
    public func all() -> [String: GameState] {
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: GameState.directory(appSupport: appSupport))) ?? []
        return Dictionary(uniqueKeysWithValues: names.compactMap(GameState.appId(fileName:)).map {
            ($0, GameState.load(appSupport: appSupport, appId: $0))
        })
    }

    /// The user's choice. Making it ends a pending offer of it.
    public func setUseLowerDirectX(_ on: Bool, appId: String) throws {
        var state = GameState.load(appSupport: appSupport, appId: appId)
        state.chooseLowerDirectX(on)
        try state.save(appSupport: appSupport, appId: appId)
    }

    /// "Not now": the suggestion is withdrawn and not made again for this game.
    public func dismiss(_ suggestion: RunSuggestion, appId: String) throws {
        var state = GameState.load(appSupport: appSupport, appId: appId)
        state.dismiss(suggestion)
        try state.save(appSupport: appSupport, appId: appId)
    }

    /// "Got it, don't show again": the tips are dismissed and no longer pending.
    public func dismissTips(_ ids: [String], appId: String) throws {
        var state = GameState.load(appSupport: appSupport, appId: appId)
        state.dismissTips(ids)
        try state.save(appSupport: appSupport, appId: appId)
    }

    /// The user's runtime for the game; nil follows the default (ADR 0057). Making it ends a pending offer of one.
    public func setVariant(_ variant: WineVariant?, appId: String) throws {
        var state = GameState.load(appSupport: appSupport, appId: appId)
        state.chooseVariant(variant)
        try state.save(appSupport: appSupport, appId: appId)
    }

    /// The runtime the launcher asked for is installed, or the user declined it: every game waiting for it stops
    /// waiting.
    public func clearPendingRuntime(_ variant: WineVariant) throws {
        for (appId, state) in all() where state.pendingRuntime?.variant == variant {
            var cleared = state
            cleared.pendingRuntime = nil
            try cleared.save(appSupport: appSupport, appId: appId)
        }
    }

    /// "Not now" to a runtime the launcher asked for: this game stops waiting, and nothing else changes. The next
    /// launch asks again if the game still needs it.
    public func clearPendingRuntime(appId: String) throws {
        var state = GameState.load(appSupport: appSupport, appId: appId)
        guard state.pendingRuntime != nil else { return }
        state.pendingRuntime = nil
        try state.save(appSupport: appSupport, appId: appId)
    }

    /// The offers waiting in the game files, by app id. `steamName` gives a game's name from Steam when it has one.
    public func pendingOffers(steamName: (String) -> String?) -> [GameOffer] {
        all().sorted { $0.key < $1.key }.flatMap { appId, state -> [GameOffer] in
            let name = steamName(appId)
            return [RunSuggestionOffer.make(appId: appId, state: state, steamName: name).map(GameOffer.suggestion),
                    RuntimeOffer.make(appId: appId, state: state, steamName: name).map(GameOffer.runtime),
                    TipsOffer.make(appId: appId, state: state, steamName: name).map(GameOffer.tips)]
                .compactMap { $0 }
        }
    }
}
