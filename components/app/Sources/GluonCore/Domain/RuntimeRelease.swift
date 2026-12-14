import Foundation

/// One published runtime of a variant, as `runtimes.json` lists it (ADR 0057): the content hash its release is named
/// after and the archive that holds it.
public struct RuntimeRelease: Equatable, Sendable {
    /// A zstd runtime archive unpacks to about three times its size, and the archive stays on disk until it is
    /// unpacked, so an install needs about four times the download.
    private static let installSpaceFactor: Int64 = 4

    /// The runtime's content hash; an installed runtime records it in `share/gluon/runtime-hash`.
    public var hash: String
    public var url: URL
    /// SHA-256 of the archive.
    public var sha256: String
    /// Size of the archive in bytes.
    public var size: Int64

    public init(hash: String, url: URL, sha256: String, size: Int64) {
        self.hash = hash
        self.url = url
        self.sha256 = sha256
        self.size = size
    }

    /// Free space an install needs while it downloads and unpacks.
    public var requiredDiskBytes: Int64 { size * Self.installSpaceFactor }
}
