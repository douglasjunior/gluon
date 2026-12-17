/// What a game requires of the runtime it runs on, beyond running on this macOS (ADR 0057). The launcher derives it
/// from `D3D12Routing`'s outcome before it chooses a runtime and records it in `GameState`, so Gluon.app offers the
/// same runtimes the launcher would pick. `WineVariant.satisfies` is the one rule that answers it.
public enum RuntimeRequirement: String, Codable, CaseIterable, Sendable {
    /// Any runtime runs the game.
    case none
    /// The launcher detected a Direct3D 12 game, which needs a runtime with a Direct3D 12 backend, whichever it is.
    case direct3D12
    /// GLUON_D3D11 names D3DMetal, set by the game's quirk or by the user: the game needs D3DMetal itself, not any
    /// Direct3D 12 backend.
    case d3dMetal

    /// The requirement as the launcher's messages name it.
    var name: String {
        switch self {
        case .none: return "no particular runtime"
        case .direct3D12: return "Direct3D 12"
        case .d3dMetal: return "D3DMetal"
        }
    }
}
