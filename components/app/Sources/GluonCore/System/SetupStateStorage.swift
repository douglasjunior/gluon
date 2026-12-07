import Foundation

extension SetupState {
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
