import Foundation

/// A game's active Wine prefix (`compatdata/<appid>/pfx`, ADR 0057) as Gluon.app asks about it before it opens a
/// program there: which variant it belongs to, and whether a Wine server is running in it. Reads only.
public struct GamePrefix: Equatable {
    /// The active prefix folder.
    public let path: String
    /// Where Wine keeps the sockets of its servers: `/tmp/.wine-<uid>`.
    private let serverDirectory: String

    /// The prefix of the game whose Steam data folder is `compatData`, or nil when the game never ran (there is no
    /// `pfx/drive_c`). Opening a program never creates a prefix.
    public init?(compatData: String, serverDirectory: String? = nil) {
        let path = FileSystem.join(compatData, "pfx")
        guard FileSystem.isDir(FileSystem.join(path, "drive_c")) else { return nil }
        self.path = path
        self.serverDirectory = serverDirectory ?? "/tmp/.wine-\(getuid())"
    }

    /// The variant the prefix belongs to (`PrefixSlots`), or nil when its marker names none Gluon knows.
    public func activeVariant() -> WineVariant? { try? PrefixSlots.variant(of: path) }

    /// A Wine server is running for this prefix: Wine names its folder after the prefix folder's device and inode,
    /// and a running server accepts connections on the `socket` in it. A socket left by a crashed server refuses them.
    public func hasLiveServer() -> Bool {
        guard let info = FileSystem.statInfo(path) else { return false }
        let name = "server-" + String(UInt64(bitPattern: Int64(info.st_dev)), radix: 16) + "-"
            + String(info.st_ino, radix: 16)
        return Self.accepts(FileSystem.join(serverDirectory, name, "socket"))
    }

    private static func accepts(_ socketPath: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8CString)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count <= capacity else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = UInt8(bitPattern: byte) }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) == 0 }
        }
    }
}
