import Foundation

public struct AnchorManifest: Codable, Equatable {
    public static let filename = ".gluon-managed.json"

    public var files: [String: String]

    public init(files: [String: String] = [:]) {
        self.files = files
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flat = try? container.decode([String: String].self) {
            self.files = flat
            return
        }
        enum CodingKeys: String, CodingKey { case files }
        let keyed = try decoder.container(keyedBy: CodingKeys.self)
        self.files = try keyed.decode([String: String].self, forKey: .files)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(files)
    }
}
