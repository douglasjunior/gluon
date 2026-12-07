import Foundation

extension AppSettings {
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
