import Foundation

/// How Gluon is attached to Steam: patched into Steam.app, or started on demand without modifying it.
public enum SteamMode: String, Codable {
    case installed, compatibility
}

/// What the setup app remembers between launches (`app-state.json`).
public struct SetupState: Codable, Equatable {
    public var setupComplete = false
    public var gptkPostponed = false
    public var steamMode: SteamMode?
    public var defaultForWindowsGames = false
    public var steamAppPath: String?
    public var lastCheck: Date?

    public init() {}
}
