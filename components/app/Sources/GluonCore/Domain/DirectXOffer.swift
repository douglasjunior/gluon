import Foundation
import GluonKit

/// The offer to run a game on its lower DirectX path, after the launcher saw it close early with an error on the
/// preferred one.
public struct DirectXOffer: Identifiable, Equatable {
    /// The Steam app id.
    public let id: String
    public let gameName: String
    /// The generation the game failed on, and the one it also supports.
    public let failed: DirectXVersion
    public let lower: DirectXVersion

    public init(id: String, gameName: String, failed: DirectXVersion, lower: DirectXVersion) {
        self.id = id
        self.gameName = gameName
        self.failed = failed
        self.lower = lower
    }

    /// The offer a game's state calls for, or nil when none is pending, the user already declined or chose, or the
    /// game has no lower path. `steamName` is the name in Steam's appmanifest when known.
    public static func make(appId: String, state: GameState, steamName: String?) -> DirectXOffer? {
        guard state.suggestionPending, !state.suggestionDismissed, !state.useLowerDirectX,
              let failed = state.preferred, let lower = state.lower else { return nil }
        return DirectXOffer(id: appId, gameName: name(appId: appId, steamName: steamName, exe: state.exe),
                            failed: failed, lower: lower)
    }

    /// Steam's name, else the executable's name without its extension, else the app id.
    static func name(appId: String, steamName: String?, exe: String) -> String {
        if let steamName, !steamName.isEmpty { return steamName }
        let file = (exe as NSString).lastPathComponent
        let stem = (file as NSString).deletingPathExtension
        return stem.isEmpty ? "App \(appId)" : stem
    }
}
