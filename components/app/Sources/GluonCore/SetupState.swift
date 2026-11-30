import Foundation

public enum SteamMode: String, Codable { case installed, compatibility }

public struct SetupState: Codable, Equatable {
    public var setupComplete = false
    public var gptkPostponed = false
    public var steamMode: SteamMode?
    public var defaultForWindowsGames = false
    public var steamAppPath: String?
    public var lastCheck: Date?
    public init() {}

    public static func load(_ paths: Paths = Paths()) -> SetupState {
        guard let d = try? Data(contentsOf: paths.stateFile) else { return SetupState() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(SetupState.self, from: d)) ?? SetupState()
    }
    public func save(_ paths: Paths = Paths()) throws {
        try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: paths.stateFile, options: .atomic)
    }
}

/// Advanced toggles; persisted for the launcher to read later (`settings.json`).
public struct AppSettings: Codable, Equatable {
    public var overlayShim = true
    public var msync = true
    public var verboseLogging = false
    public init() {}
    public static func load(_ paths: Paths = Paths()) -> AppSettings {
        guard let d = try? Data(contentsOf: paths.settingsFile) else { return AppSettings() }
        return (try? JSONDecoder().decode(AppSettings.self, from: d)) ?? AppSettings()
    }
    public func save(_ paths: Paths = Paths()) throws {
        try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: paths.settingsFile, options: .atomic)
    }
}
