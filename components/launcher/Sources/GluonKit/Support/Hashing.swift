import CryptoKit
import Foundation

/// The one SHA-256 of Gluon, shared by the launcher and Gluon.app: anchor files, Valve's downloads and the files the
/// launcher places in Steam libraries are all compared by it.
public enum Hashing {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The hash of a file's content, or nil when it cannot be read.
    public static func sha256Hex(file path: String) -> String? {
        FileSystem.readBytes(path).map { sha256Hex(Data($0)) }
    }
}
