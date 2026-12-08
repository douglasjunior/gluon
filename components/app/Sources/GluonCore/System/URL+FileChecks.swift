import Foundation
import GluonKit

/// File checks on URLs, so GluonCore works with `URL` throughout. They use the launcher's POSIX checks, which see a
/// symlink itself where FileManager would follow it.
extension URL {
    /// Something is at this path, even a symlink whose target is missing.
    var entryExists: Bool { FileSystem.entryExists(path) }
    /// A directory is at this path, following symlinks.
    var isExistingDirectory: Bool { FileSystem.isDir(path) }
    /// A regular file is at this path, following symlinks.
    var isRegularFile: Bool { FileSystem.isFile(path) }
    /// This path is a symlink, whatever it points to.
    var isSymlink: Bool { FileSystem.isLink(path) }
    /// Where the symlink at this path points, or nil when it is not a symlink.
    var symlinkDestination: String? { FileSystem.readlink(path) }
}
