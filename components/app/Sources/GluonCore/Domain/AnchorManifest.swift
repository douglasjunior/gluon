import Foundation

/// The anchor files Gluon copied from the runtime into the anchors folder, with their hashes, so a sync replaces or
/// removes only those and leaves files the user put there.
public struct AnchorManifest: Codable, Equatable {
    public static let filename = ".gluon-managed.json"

    public var files: [String: String]

    public init(files: [String: String] = [:]) {
        self.files = files
    }

    /// The file is the plain JSON object of `files`.
    public init(from decoder: Decoder) throws {
        files = try decoder.singleValueContainer().decode([String: String].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(files)
    }
}
