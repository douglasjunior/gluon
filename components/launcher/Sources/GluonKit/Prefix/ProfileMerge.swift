import Foundation

/// Directory merges used when two copies of the same profile folder exist. Nothing is deleted except exact
/// duplicates and emptied source directories; whatever loses a conflict is moved to a backup ("trash") directory.
extension ProfileLayout {
    /// Moves entries of src that dst lacks into dst; whatever conflicts goes to trash.
    func mergeMissing(_ src: String, _ dst: String, _ trash: String) throws {
        for name in try FileSystem.directoryEntries(src).sorted() {
            let source = FileSystem.join(src, name), destination = FileSystem.join(dst, name)
            if !FileSystem.entryExists(destination) {
                try ops.move(source, destination)
            } else if isRealDir(source) && isRealDir(destination) {
                try mergeMissing(source, destination, FileSystem.join(trash, name))
            } else if FileSystem.isLink(source) && FileSystem.isLink(destination) &&
                        FileSystem.readlink(source) == FileSystem.readlink(destination) {
                try ops.unlink(source)
            } else {
                try ops.createDirectories(trash)
                try ops.move(source, FileSystem.join(trash, name))
            }
        }
        try? ops.rmdir(src)
    }

    /// Merges src into dst. Missing entries are moved; on a file conflict the newer mtime stays in dst and the
    /// other copy goes to trash. Empty source directories are removed.
    func mergeNewer(_ src: String, _ dst: String, _ trash: String) throws {
        for name in try FileSystem.directoryEntries(src).sorted() {
            let source = FileSystem.join(src, name)
            let destination = FileSystem.join(dst, name)
            let backup = FileSystem.join(trash, name)
            let bothFiles = isRealFile(source) && isRealFile(destination)
            if !FileSystem.entryExists(destination) {
                try ops.move(source, destination)
            } else if isRealDir(source) && isRealDir(destination) {
                try mergeNewer(source, destination, backup)
            } else if bothFiles && FileSystem.size(source) == FileSystem.size(destination)
                        && FileSystem.readBytes(source) == FileSystem.readBytes(destination) {
                try ops.unlink(source)                         // identical duplicate
            } else {
                try ops.createDirectories(trash)
                if bothFiles, let sourceTime = FileSystem.mtime(source, follow: false),
                   let destinationTime = FileSystem.mtime(destination, follow: false), sourceTime > destinationTime {
                    try ops.move(destination, backup)
                    try ops.move(source, destination)
                } else {
                    try ops.move(source, backup)
                }
            }
        }
        try? ops.rmdir(src)
    }

    private func isRealDir(_ path: String) -> Bool { FileSystem.isDir(path) && !FileSystem.isLink(path) }
    private func isRealFile(_ path: String) -> Bool { FileSystem.isFile(path) && !FileSystem.isLink(path) }
}
