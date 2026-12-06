import Foundation

/// Directory merges used when two copies of the same profile folder exist. Nothing is deleted except exact
/// duplicates and emptied source directories; whatever loses a conflict is moved to a backup ("trash") directory.
extension ProfileLayout {
    /// Moves entries of src that dst lacks into dst; whatever conflicts goes to trash.
    func mergeMissing(_ src: String, _ dst: String, _ trash: String) throws {
        for name in try FS.listdir(src).sorted() {
            let source = FS.join(src, name), destination = FS.join(dst, name)
            if !FS.lexists(destination) {
                try ops.move(source, destination)
            } else if isRealDir(source) && isRealDir(destination) {
                try mergeMissing(source, destination, FS.join(trash, name))
            } else if FS.isLink(source) && FS.isLink(destination) && FS.readlink(source) == FS.readlink(destination) {
                try ops.unlink(source)
            } else {
                try ops.makedirs(trash)
                try ops.move(source, FS.join(trash, name))
            }
        }
        try? ops.rmdir(src)
    }

    /// Merges src into dst. Missing entries are moved; on a file conflict the newer mtime stays in dst and the
    /// other copy goes to trash. Empty source directories are removed.
    func mergeNewer(_ src: String, _ dst: String, _ trash: String) throws {
        for name in try FS.listdir(src).sorted() {
            let source = FS.join(src, name), destination = FS.join(dst, name), backup = FS.join(trash, name)
            let bothFiles = isRealFile(source) && isRealFile(destination)
            if !FS.lexists(destination) {
                try ops.move(source, destination)
            } else if isRealDir(source) && isRealDir(destination) {
                try mergeNewer(source, destination, backup)
            } else if bothFiles && FS.size(source) == FS.size(destination)
                        && FS.readBytes(source) == FS.readBytes(destination) {
                try ops.unlink(source)                         // identical duplicate
            } else {
                try ops.makedirs(trash)
                if bothFiles, let sourceTime = FS.mtime(source, follow: false),
                   let destinationTime = FS.mtime(destination, follow: false), sourceTime > destinationTime {
                    try ops.move(destination, backup)
                    try ops.move(source, destination)
                } else {
                    try ops.move(source, backup)
                }
            }
        }
        try? ops.rmdir(src)
    }

    private func isRealDir(_ path: String) -> Bool { FS.isDir(path) && !FS.isLink(path) }
    private func isRealFile(_ path: String) -> Bool { FS.isFile(path) && !FS.isLink(path) }
}
