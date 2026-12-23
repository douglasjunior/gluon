/// What the launcher recorded of a game's last start from Steam, the only run that sees the game's command line and
/// launch options. Gluon.app and what runs beside the game (a program of its Windows, Steam's install script
/// evaluator) see neither, so they go by this record (`D3D12Routing.follow`, `VariantResolver.requirement`).
public struct GameStart: Codable, Equatable {
    /// What the start required of its runtime (`D3D12Routing`).
    public var requirement: RuntimeRequirement
    /// The start was routed to D3DMetal, on a runtime that has it.
    public var usesD3DMetal: Bool
    /// The runtime the start ran on, when the game's launch options chose it over what Gluon alone picks
    /// (`VariantResolver.launchOptionsVariant`), else nil.
    public var launchOptionsVariant: WineVariant?

    public init(requirement: RuntimeRequirement, usesD3DMetal: Bool, launchOptionsVariant: WineVariant? = nil) {
        self.requirement = requirement
        self.usesD3DMetal = usesD3DMetal
        self.launchOptionsVariant = launchOptionsVariant
    }
}
