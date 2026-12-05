import Foundation

/// Filesystem and path helpers with POSIX os.path-style semantics (dirname/basename/join/normpath/relpath/realpath),
/// kept exact because prefix migration and Steam path handling depend on them.
/// Only the predicates the app uses are public; everything else is internal to the launcher.
public enum FS {
    // MARK: Predicates

    static func statInfo(_ path: String, follow: Bool = true) -> stat? {
        var st = stat()
        let result = follow ? stat(path, &st) : lstat(path, &st)
        return result == 0 ? st : nil
    }

    private static func hasType(_ path: String, _ type: mode_t, follow: Bool = true) -> Bool {
        statInfo(path, follow: follow).map { ($0.st_mode & S_IFMT) == type } ?? false
    }

    public static func exists(_ path: String) -> Bool { statInfo(path) != nil }
    public static func lexists(_ path: String) -> Bool { statInfo(path, follow: false) != nil }
    public static func isDir(_ path: String) -> Bool { hasType(path, S_IFDIR) }
    public static func isFile(_ path: String) -> Bool { hasType(path, S_IFREG) }
    public static func isLink(_ path: String) -> Bool { hasType(path, S_IFLNK, follow: false) }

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

    /// os.listdir: raw readdir order (the order matters for action logs and the D3D12 scan), without . and ..
    static func listdir(_ path: String) throws -> [String] {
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

    static func makedirs(_ path: String) throws {
        if isDir(path) { return }
        let parent = dirname(path)
        if !parent.isEmpty && parent != path && !isDir(parent) { try makedirs(parent) }
        if Darwin.mkdir(path, 0o777) != 0 && !(Foundation.errno == EEXIST && isDir(path)) {
            throw OSErr.errno(Foundation.errno, path)
        }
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

    /// shutil.copy2 for a single file (data + mode + times); overwrites.
    static func copy2(_ src: String, _ dst: String) throws {
        if copyfile(src, dst, nil, copyfile_flags_t(COPYFILE_ALL)) != 0 { throw OSErr.errno(Foundation.errno, src) }
    }

    /// shutil.move: a destination directory receives the source inside it; rename, else copy + delete.
    static func move(_ src: String, _ dst: String) throws {
        var target = dst
        if isDir(dst) {
            target = join(dst, basename(src.hasSuffix("/") ? String(src.dropLast()) : src))
            if lexists(target) { throw OSErr("Destination path '\(target)' already exists") }
        }
        if Darwin.rename(src, target) == 0 { return }
        let code = Foundation.errno
        guard code == EXDEV else { throw OSErr.errno(code, src) }
        do {
            try FileManager.default.copyItem(atPath: src, toPath: target)
            try FileManager.default.removeItem(atPath: src)
        } catch { throw OSErr("\(error)") }
    }

    // MARK: os.path string functions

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

    static func normpath(_ path: String) -> String {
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

    static func cwd() -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        return getcwd(&buffer, buffer.count) != nil ? String(cString: buffer) : "/"
    }

    static func abspath(_ path: String) -> String { normpath(path.hasPrefix("/") ? path : join(cwd(), path)) }

    /// os.path.realpath (non-strict): resolves symlinks as far as the path exists.
    static func realpath(_ path: String) -> String {
        let absolute = path.hasPrefix("/") ? path : join(cwd(), path)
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

    static func relpath(_ path: String, start: String) -> String {
        let target = components(of: abspath(path))
        let origin = components(of: abspath(start))
        var common = 0
        while common < target.count && common < origin.count && target[common] == origin[common] { common += 1 }
        let parts = Array(repeating: "..", count: origin.count - common) + target[common...]
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }

    private static func components(of path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }
}
