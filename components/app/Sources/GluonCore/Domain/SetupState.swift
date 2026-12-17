import Foundation

/// What the setup app remembers between launches (`app-state.json`).
public struct SetupState: Codable, Equatable {
    public var setupComplete = false
    public var gptkPostponed = false
    public var steamMode: SteamMode?
    /// "Use Gluon for all Windows games": on until the user turns it off, so a first setup keeps Gluon as Steam's
    /// default for Windows games.
    public var defaultForWindowsGames = true
    public var steamAppPath: String?
    public var lastCheck: Date?

    public init() {}
}
