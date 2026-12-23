import XCTest
@testable import GluonKit

final class GamePrefixTests: XCTestCase {
    var tmp = ""
    /// Unix socket paths are short: the server folder cannot be under the long temporary folder.
    var servers = ""
    override func setUp() {
        tmp = makeTemp()
        servers = "/tmp/gk-" + String(UUID().uuidString.prefix(8))
        mkdir(servers)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(atPath: tmp)
        try? FileManager.default.removeItem(atPath: servers)
    }

    private func prefix(variant: String? = nil) -> GamePrefix? {
        let compat = FileSystem.join(tmp, "compatdata/7")
        mkdir(FileSystem.join(compat, "pfx/drive_c"))
        if let variant { write(FileSystem.join(compat, "pfx/.gluon-variant"), variant + "\n") }
        return GamePrefix(compatData: compat, serverDirectory: servers)
    }

    func testAGameThatNeverRanHasNoPrefix() {
        XCTAssertNil(GamePrefix(compatData: FileSystem.join(tmp, "compatdata/7")))
        mkdir(FileSystem.join(tmp, "compatdata/8/pfx"))
        XCTAssertNil(GamePrefix(compatData: FileSystem.join(tmp, "compatdata/8")), "no drive_c yet")
    }

    func testTheActiveVariantIsTheMarkersAndCxWithoutOne() throws {
        XCTAssertEqual(try XCTUnwrap(prefix()).activeVariant(), .cx)
        XCTAssertEqual(try XCTUnwrap(prefix(variant: "arm64")).activeVariant(), .arm64)
        XCTAssertNil(try XCTUnwrap(prefix(variant: "nonsense")).activeVariant())
    }

    /// Fixed vectors of Wine's `server-%llx-%llx`, so the test of the probe does not repeat the code's own formula. The
    /// first is the folder measured for a real prefix (`100000f`, `3139332`).
    func testTheServerFolderNameIsWinesPrintfOfDeviceAndInode() {
        XCTAssertEqual(GamePrefix.serverFolderName(device: 0x100000f, inode: 0x3139332), "server-100000f-3139332")
        XCTAssertEqual(GamePrefix.serverFolderName(device: -1, inode: 0xfffffffffffffff0),
                       "server-ffffffffffffffff-fffffffffffffff0")
        XCTAssertEqual(GamePrefix.serverFolderName(device: Int32.min, inode: 1), "server-ffffffff80000000-1")
        XCTAssertEqual(GamePrefix.serverFolderName(device: 0, inode: 0), "server-0-0")
    }

    /// Listens on the socket Wine's server would have for `prefix`.
    private func listen(for prefix: GamePrefix) throws -> Int32 {
        let info = try XCTUnwrap(FileSystem.statInfo(prefix.path))
        let folder = FileSystem.join(servers, GamePrefix.serverFolderName(device: info.st_dev, inode: info.st_ino))
        mkdir(folder)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(FileSystem.join(folder, "socket").utf8CString)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = UInt8(bitPattern: byte) }
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 4), 0)
        return fd
    }

    func testAServerIsLiveWhileItsSocketAcceptsAndDeadAfterItEnds() throws {
        let prefix = try XCTUnwrap(prefix())
        XCTAssertFalse(prefix.hasLiveServer(), "no server folder")
        let fd = try listen(for: prefix)
        XCTAssertTrue(prefix.hasLiveServer())
        close(fd)
        XCTAssertFalse(prefix.hasLiveServer(), "the socket file stays behind after a crash and refuses connections")
    }

    func testAnotherPrefixesServerIsNotThisOnes() throws {
        let prefix = try XCTUnwrap(prefix())
        let other = FileSystem.join(tmp, "compatdata/9")
        mkdir(FileSystem.join(other, "pfx/drive_c"))
        let fd = try listen(for: try XCTUnwrap(GamePrefix(compatData: other, serverDirectory: servers)))
        defer { close(fd) }
        XCTAssertFalse(prefix.hasLiveServer())
    }
}
