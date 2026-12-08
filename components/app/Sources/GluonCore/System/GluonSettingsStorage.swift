import Foundation
import GluonKit

extension GluonSettings {
    public static func load(_ paths: Paths = Paths()) -> GluonSettings {
        guard let data = try? Data(contentsOf: paths.settingsFile) else { return GluonSettings() }
        return (try? JSONDecoder().decode(GluonSettings.self, from: data)) ?? GluonSettings()
    }

    public func save(_ paths: Paths = Paths()) throws {
        try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: paths.settingsFile, options: .atomic)
    }
}
