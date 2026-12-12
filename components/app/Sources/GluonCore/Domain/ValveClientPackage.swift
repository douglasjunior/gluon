import Foundation

/// One package of Valve's client manifest: the file to download and the checks it must pass.
public struct ValveClientPackage: Equatable {
    public var name: String
    /// File name below the CDN, with the content hash Valve appends.
    public var file: String
    public var size: Int
    /// SHA-256 of the downloaded file, lowercase hex.
    public var sha2: String
}

/// Valve's public client CDN and its manifest format: what the Steam client itself reads to update.
public enum ValveClient {
    public static let cdn = URL(string: "https://client-update.steamstatic.com/")!
    /// The Linux client's manifest; Linux Steam fills its `legacycompat` folder from the package below (ADR 0039).
    public static let manifestName = "steam_client_ubuntu12"
    public static let legacyCompatPackage = "bins_misc_ubuntu12"

    public static func url(of file: String) -> URL { cdn.appendingPathComponent(file) }

    /// The package called `name`, or nil when the manifest lacks it or it misses a field.
    public static func package(named name: String, in manifest: String) -> ValveClientPackage? {
        guard let block = VDF.find(name, in: VDF.parse(manifest)),
              let file = VDF.string("file", block),
              let size = VDF.string("size", block).flatMap({ Int($0) }),
              let sha2 = VDF.string("sha2", block) else { return nil }
        return ValveClientPackage(name: name, file: file, size: size, sha2: sha2)
    }
}
