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

    public static func load(_ paths: Paths = Paths()) -> SetupState {
        guard let data = try? Data(contentsOf: paths.stateFile) else { return SetupState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SetupState.self, from: data)) ?? SetupState()
    }

    public func save(_ paths: Paths = Paths()) throws {
        try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: paths.stateFile, options: .atomic)
    }
}
