import Foundation

/// Advanced toggles; persisted for the launcher to read later (`settings.json`).
public struct AppSettings: Codable, Equatable {
    public var overlayShim = true
    public var msync = true
    public var verboseLogging = false

    public init() {}

    public static func load(_ paths: Paths = Paths()) -> AppSettings {
        guard let data = try? Data(contentsOf: paths.settingsFile) else { return AppSettings() }
        return (try? JSONDecoder().decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    public func save(_ paths: Paths = Paths()) throws {
        try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: paths.settingsFile, options: .atomic)
    }
}
