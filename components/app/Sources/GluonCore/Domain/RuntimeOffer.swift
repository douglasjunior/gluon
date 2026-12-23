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
