import Foundation
import GluonKit

/// The offer to run a game on its lower DirectX path, after the launcher saw it close early. Its wording is in
/// `DirectXOffer+Presentation.swift`.
public struct DirectXOffer: Identifiable, Equatable {
    /// The Steam app id.
    public let id: String
    /// Steam's name for the game, else the executable's; nil when neither is known.
    public let gameName: String?
    /// The generation the game also supports.
    public let lower: DirectXVersion

    public init(id: String, gameName: String?, lower: DirectXVersion) {
        self.id = id
        self.gameName = gameName
        self.lower = lower
    }

    /// The offer a game's state calls for, or nil when none is pending, the user already declined or chose, or the
    /// game has no lower path. `steamName` is the name in Steam's appmanifest when known.
    public static func make(appId: String, state: GameState, steamName: String?) -> DirectXOffer? {
        guard state.suggestionPending, !state.suggestionDismissed, !state.useLowerDirectX,
              let lower = state.lower else { return nil }
        return DirectXOffer(id: appId, gameName: name(steamName: steamName, exe: state.exe), lower: lower)
    }

    /// Steam's name, else the executable's name without its extension, else nil.
    static func name(steamName: String?, exe: String) -> String? {
        if let steamName, !steamName.isEmpty { return steamName }
        let stem = ((exe as NSString).lastPathComponent as NSString).deletingPathExtension
        return stem.isEmpty ? nil : stem
    }
}
