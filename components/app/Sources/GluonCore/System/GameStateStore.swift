import Foundation
import GluonKit

/// Reads and writes the per-game files (`GameState`) in the app-support folder. The launcher writes them too, so
/// every change reloads the file first and touches only the fields it owns.
public struct GameStateStore {
    public var paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    private func file(_ appId: String) -> URL {
        paths.gamesDir.appendingPathComponent(GameState.fileName(appId: appId))
    }

    /// The saved state, or the defaults when the game has none.
    public func load(appId: String) -> GameState {
        guard GameState.isValid(appId: appId), let data = try? Data(contentsOf: file(appId)) else { return GameState() }
        return GameState.decode(data)
    }

    public func save(_ state: GameState, appId: String) throws {
        guard GameState.isValid(appId: appId) else { return }
        try FileManager.default.createDirectory(at: paths.gamesDir, withIntermediateDirectories: true)
        try state.encoded().write(to: file(appId), options: .atomic)
    }

    /// Every game with a state file, by app id.
    public func all() -> [String: GameState] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.gamesDir.path)) ?? []
        let appIds = names.compactMap(GameState.appId(fileName:))
        return Dictionary(uniqueKeysWithValues: appIds.map { ($0, load(appId: $0)) })
    }

    /// The user's choice. Making it ends any pending offer.
    public func setUseLowerDirectX(_ on: Bool, appId: String) throws {
        var state = load(appId: appId)
        state.useLowerDirectX = on
        state.suggestionPending = false
        try save(state, appId: appId)
    }

    /// "Not now": the offer is withdrawn and not made again for this game.
    public func dismissOffer(appId: String) throws {
        var state = load(appId: appId)
        state.suggestionPending = false
        state.suggestionDismissed = true
        try save(state, appId: appId)
    }

    /// The offers waiting in the game files, by app id. `steamName` gives a game's name from Steam when it has one.
    public func pendingOffers(steamName: (String) -> String?) -> [DirectXOffer] {
        all().sorted { $0.key < $1.key }.compactMap {
            DirectXOffer.make(appId: $0.key, state: $0.value, steamName: steamName($0.key))
        }
    }
}
