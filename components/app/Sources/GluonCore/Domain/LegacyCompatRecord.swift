import Foundation

/// Which Valve package the fetched legacycompat files came from, kept next to them so a repeated setup can tell
/// whether Valve published something newer.
public struct LegacyCompatRecord: Codable, Equatable {
    public static let fileName = "package.json"

    public var package: String
    public var file: String
    public var sha2: String

    public init(package: ValveClientPackage) {
        self.package = package.name
        file = package.file
        sha2 = package.sha2
    }

    /// Whether the files must be fetched: none yet, one missing, or Valve's package is not the recorded one.
    public static func needsFetch(installed: LegacyCompatRecord?, filesPresent: Bool,
                                  available: ValveClientPackage) -> Bool {
        !filesPresent || installed?.sha2 != available.sha2
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> LegacyCompatRecord {
        try JSONDecoder().decode(LegacyCompatRecord.self, from: data)
    }
}
