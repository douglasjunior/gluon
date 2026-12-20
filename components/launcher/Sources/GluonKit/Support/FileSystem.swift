import Foundation

/// File and path helpers on path strings, the form the launcher hands to Wine, Steam and the environment. The path
/// functions work on the text the way Python's os.path does, which prefix migration and Steam path handling were
/// written against: basename("a/b/") is "", dirname("c.exe") is "", a leading "//" is kept, and realpath resolves
/// links only as far as the path exists. The file predicates are public for the app's `URL` helpers; everything else
/// is internal to the launcher.
public enum FileSystem {
    // MARK: Predicates

    static func statInfo(_ path: String, follow: Bool = true) -> stat? {
        var st = stat()
        let result = follow ? stat(path, &st) : lstat(path, &st)
        return result == 0 ? st : nil
    }

    private static func hasType(_ path: String, _ type: mode_t, follow: Bool = true) -> Bool {
        statInfo(path, follow: follow).map { ($0.st_mode & S_IFMT) == type } ?? false
    }

    static func exists(_ path: String) -> Bool { statInfo(path) != nil }
    public static func entryExists(_ path: String) -> Bool { statInfo(path, follow: false) != nil }
    public static func isDir(_ path: String) -> Bool { hasType(path, S_IFDIR) }
    public static func isFile(_ path: String) -> Bool { hasType(path, S_IFREG) }
    public static func isLink(_ path: String) -> Bool { hasType(path, S_IFLNK, follow: false) }
    /// Whether this process may write in `path` (`access(W_OK)`, which follows a link).
    static func isWritable(_ path: String) -> Bool { access(path, W_OK) == 0 }

    static func mtime(_ path: String, follow: Bool = true) -> Double? {
        statInfo(path, follow: follow).map { Double($0.st_mtimespec.tv_sec) + Double($0.st_mtimespec.tv_nsec) * 1e-9 }
    }

    static func size(_ path: String) -> Int64? { statInfo(path).map { Int64($0.st_size) } }

    public static func readlink(_ path: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: path)
    }

    static func readBytes(_ path: String, limit: Int? = nil) -> [UInt8]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let data: Data?
        if let limit = limit { data = try? handle.read(upToCount: limit) } else { data = try? handle.readToEnd() }
        return [UInt8](data ?? Data())
    }

    /// The last `limit` bytes of the file (all of it when it is shorter). Best effort: the caller only searches the
    /// text, so a failed seek or read leaves less (or all) of the file rather than an error; nil means unopenable.
    static func readTail(_ path: String, limit: Int) -> [UInt8]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: size > UInt64(limit) ? size - UInt64(limit) : 0)
        return [UInt8]((try? handle.readToEnd()) ?? Data())
    }

    /// Entries in readdir order (action logs and the D3D12 scan depend on it), without . and ..
    static func directoryEntries(_ path: String) throws -> [String] {
        guard let dir = opendir(path) else { throw OSErr.errno(Foundation.errno, path) }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    // MARK: Mutations (throw OSErr)

    static func createDirectories(_ path: String) throws {
        if isDir(path) { return }
        let parent = dirname(path)
        if !parent.isEmpty && parent != path && !isDir(parent) { try createDirectories(parent) }
        if Darwin.mkdir(path, 0o777) != 0 && !(Foundation.errno == EEXIST && isDir(path)) {
            throw OSErr.errno(Foundation.errno, path)
        }
    }

    /// Replaces the file in one step (a temporary file, then a rename), so a reader never sees half a file and a
    /// failed write keeps the old one.
    static func writeText(_ text: String, to path: String) throws {
        do {
            try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch { throw OSErr("\(error)") }
    }

    static func mkdir(_ path: String) throws {
        if Darwin.mkdir(path, 0o777) != 0 { throw OSErr.errno(Foundation.errno, path) }
    }

    static func unlink(_ path: String) throws {
        if Darwin.unlink(path) != 0 { throw OSErr.errno(Foundation.errno, path) }
    }

    static func rmdir(_ path: String) throws {
        if Darwin.rmdir(path) != 0 { throw OSErr.errno(Foundation.errno, path) }
    }

    static func rename(_ src: String, _ dst: String) throws {
        if Darwin.rename(src, dst) != 0 { throw OSErr.errno(Foundation.errno, src) }
    }

    static func symlink(_ target: String, _ path: String) throws {
        if Darwin.symlink(target, path) != 0 { throw OSErr.errno(Foundation.errno, path) }
    }

    /// Copies one file with its mode and times, overwriting the destination.
    static func copyFile(_ src: String, _ dst: String) throws {
        if copyfile(src, dst, nil, copyfile_flags_t(COPYFILE_ALL)) != 0 { throw OSErr.errno(Foundation.errno, src) }
    }

    /// Moves into the destination when it is a directory; renames, or copies and deletes across volumes.
    static func move(_ src: String, _ dst: String) throws {
        var target = dst
        if isDir(dst) {
            target = join(dst, basename(src.hasSuffix("/") ? String(src.dropLast()) : src))
            if entryExists(target) { throw OSErr("Destination path '\(target)' already exists") }
        }
        if Darwin.rename(src, target) == 0 { return }
        let code = Foundation.errno
        guard code == EXDEV else { throw OSErr.errno(code, src) }
        do {
            try FileManager.default.copyItem(atPath: src, toPath: target)
            try FileManager.default.removeItem(atPath: src)
        } catch { throw OSErr("\(error)") }
    }

    // MARK: Path strings

    static func join(_ first: String, _ rest: String...) -> String { joinList(first, rest) }

    static func joinList(_ first: String, _ rest: [String]) -> String {
        var path = first
        for part in rest {
            if part.hasPrefix("/") {
                path = part
            } else if path.isEmpty || path.hasSuffix("/") {
                path += part
            } else {
                path += "/" + part
            }
        }
        return path
    }

    /// The Z:\ form of a host path, as Wine sees it.
    static func windowsPath(of hostPath: String) -> String {
        "Z:" + hostPath.replacingOccurrences(of: "/", with: "\\")
    }

    static func basename(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    static func dirname(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        var head = String(path[...slash])
        if !head.allSatisfy({ $0 == "/" }) {
            while head.hasSuffix("/") { head.removeLast() }
        }
        return head
    }

    static func normalized(_ path: String) -> String {
        if path.isEmpty { return "." }
        var leadingSlashes = 0
        if path.hasPrefix("/") {
            leadingSlashes = 1
            if path.hasPrefix("//") && !path.hasPrefix("///") { leadingSlashes = 2 }
        }
        var components: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component != ".." || (leadingSlashes == 0 && components.isEmpty) || components.last == ".." {
                components.append(String(component))
            } else if !components.isEmpty {
                components.removeLast()
            }
        }
        let result = String(repeating: "/", count: leadingSlashes) + components.joined(separator: "/")
        return result.isEmpty ? "." : result
    }

    static func currentDirectory() -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        return getcwd(&buffer, buffer.count) != nil ? String(cString: buffer) : "/"
    }

    static func absolutePath(_ path: String) -> String {
        normalized(path.hasPrefix("/") ? path : join(currentDirectory(), path))
    }

    /// Resolves symlinks as far as the path exists (a missing tail is kept as is).
    static func realpath(_ path: String) -> String {
        let absolute = path.hasPrefix("/") ? path : join(currentDirectory(), path)
        var pending = components(of: absolute).reversed().map { $0 }
        var resolved: [String] = []
        var linksFollowed = 0
        let maxLinks = 40
        while let component = pending.popLast() {
            if component == "." { continue }
            if component == ".." {
                if !resolved.isEmpty { resolved.removeLast() }
                continue
            }
            let candidate = "/" + (resolved + [component]).joined(separator: "/")
            if isLink(candidate), let target = readlink(candidate), linksFollowed < maxLinks {
                linksFollowed += 1
                if target.hasPrefix("/") { resolved = [] }
                pending.append(contentsOf: components(of: target).reversed())
            } else {
                resolved.append(component)
            }
        }
        return "/" + resolved.joined(separator: "/")
    }

    static func relativePath(_ path: String, from start: String) -> String {
        let target = components(of: absolutePath(path))
        let origin = components(of: absolutePath(start))
        var common = 0
        while common < target.count && common < origin.count && target[common] == origin[common] { common += 1 }
        let parts = Array(repeating: "..", count: origin.count - common) + target[common...]
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }

    private static func components(of path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }
}
