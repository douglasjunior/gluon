import Foundation
import GluonKit

/// The offer of a remedy, after the launcher saw a game close early (`RunSuggestion`): its lower DirectX path or the
/// other runtime. Its wording is in `RunSuggestionOffer+Presentation.swift`.
public struct RunSuggestionOffer: Identifiable, Equatable {
    /// The Steam app id.
    public let id: String
    /// Steam's name for the game, else the executable's; nil when neither is known.
    public let gameName: String?
    public let suggestion: RunSuggestion

    public init(id: String, gameName: String?, suggestion: RunSuggestion) {
        self.id = id
        self.gameName = gameName
        self.suggestion = suggestion
    }

    /// The offer a game's state calls for, or nil when none is pending or the game already follows it (the user
    /// changed it by hand since the launcher recorded it). `steamName` is the name in Steam's appmanifest when known.
    public static func make(appId: String, state: GameState, steamName: String?) -> RunSuggestionOffer? {
        guard let suggestion = state.pendingSuggestion, isOpen(suggestion, for: state) else { return nil }
        return RunSuggestionOffer(id: appId, gameName: name(steamName: steamName, exe: state.exe),
                                  suggestion: suggestion)
    }

    private static func isOpen(_ suggestion: RunSuggestion, for state: GameState) -> Bool {
        switch suggestion {
        case .lowerDirectX(let version): return !state.useLowerDirectX && state.lower == version
        case .variant(let variant): return state.variant != variant
        }
    }

    /// Steam's name, else the executable's name without its extension, else nil.
    static func name(steamName: String?, exe: String) -> String? {
        if let steamName, !steamName.isEmpty { return steamName }
        let stem = ((exe as NSString).lastPathComponent as NSString).deletingPathExtension
        return stem.isEmpty ? nil : stem
    }
}
