import Foundation

/// A game's active Wine prefix (`PrefixSlots`, ADR 0057) as Gluon.app asks about it before it opens a
/// program there: which variant it belongs to, and whether a Wine server is running in it. Reads only.
public struct GamePrefix: Equatable {
    /// The active prefix folder.
    public let path: String
    /// Where the folders of Wine's servers are (`defaultServerDirectory`).
    private let serverDirectory: String

    /// The prefix of the game whose Steam data folder is `compatData`, or nil when the game never ran (there is no
    /// `drive_c` in it). Opening a program never creates a prefix.
    public init?(compatData: String, serverDirectory: String? = nil) {
        let path = PrefixSlots.activePrefix(in: compatData)
        guard FileSystem.isDir(PrefixSlots.driveC(of: path)) else { return nil }
        self.path = path
        self.serverDirectory = serverDirectory ?? Self.defaultServerDirectory
    }

    /// The variant the prefix belongs to (`PrefixSlots`), or nil when its marker names none Gluon knows.
    public func activeVariant() -> WineVariant? { try? PrefixSlots.variant(of: path) }

    /// A Wine server is running for this prefix: Wine names its folder after the prefix folder's device and inode,
    /// and a running server accepts connections on the `socket` in it. A socket left by a crashed server refuses them.
    public func hasLiveServer() -> Bool {
        guard let info = FileSystem.statInfo(path) else { return false }
        let name = Self.serverFolderName(device: info.st_dev, inode: info.st_ino)
        return Self.accepts(FileSystem.join(serverDirectory, name, "socket"))
    }

    /// `/tmp/.wine-<uid>`, where `init_server_dir` in Wine's `dlls/ntdll/unix/server.c` puts the server folders on
    /// macOS.
    private static var defaultServerDirectory: String { "/tmp/.wine-\(getuid())" }

    /// The folder of a prefix's Wine server, as `init_server_dir` in Wine's `dlls/ntdll/unix/server.c` names it:
    /// `server-%llx-%llx` of `(unsigned long long)st_dev` and `st_ino` of the prefix folder. `dev_t` is signed on
    /// macOS, so a negative device is sign-extended to 64 bits as the C cast does.
    static func serverFolderName(device: Int32, inode: UInt64) -> String {
        "server-" + String(UInt64(bitPattern: Int64(device)), radix: 16) + "-" + String(inode, radix: 16)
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
