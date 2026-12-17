import Foundation

/// Puts a staged directory where another one was in a single step, so the launcher never sees a half-replaced
/// runtime or tool: `renamex_np(RENAME_SWAP)` exchanges the two entries, then the old one is deleted from the staging
/// path. The staged directory must be on the same volume as the destination.
enum DirectoryReplacement {
    static func replace(_ destination: URL, with staged: URL) throws {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            guard destination.entryExists else {
                try fileManager.moveItem(at: staged, to: destination)
                return
            }
            guard renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                              userInfo: [NSFilePathErrorKey: destination.path])
            }
            try fileManager.removeItem(at: staged)
        } catch { throw SetupError(wrapping: error) }
    }
}
