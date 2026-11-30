import Foundation

/// Filesystem and path helpers with POSIX os.path-style semantics (dirname/basename/join/normpath/relpath/realpath),
/// kept exact because prefix migration and Steam path handling depend on them.
public struct OSErr: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
    static func errno(_ code: Int32, _ path: String) -> OSErr {
        OSErr("[Errno \(code)] \(String(cString: strerror(code))): '\(path)'")
    }
}

public enum FS {
    // MARK: predicates
    public static func statInfo(_ p: String, follow: Bool = true) -> stat? {
        var st = stat()
        let r = follow ? stat(p, &st) : lstat(p, &st)
        return r == 0 ? st : nil
    }
    public static func exists(_ p: String) -> Bool { statInfo(p) != nil }
    public static func lexists(_ p: String) -> Bool { statInfo(p, follow: false) != nil }
    public static func isDir(_ p: String) -> Bool { statInfo(p).map { ($0.st_mode & S_IFMT) == S_IFDIR } ?? false }
    public static func isFile(_ p: String) -> Bool { statInfo(p).map { ($0.st_mode & S_IFMT) == S_IFREG } ?? false }
    public static func isLink(_ p: String) -> Bool { statInfo(p, follow: false).map { ($0.st_mode & S_IFMT) == S_IFLNK } ?? false }
    public static func mtime(_ p: String, follow: Bool = true) -> Double? {
        statInfo(p, follow: follow).map { Double($0.st_mtimespec.tv_sec) + Double($0.st_mtimespec.tv_nsec) * 1e-9 }
    }
    public static func size(_ p: String) -> Int64? { statInfo(p).map { Int64($0.st_size) } }
    public static func readlink(_ p: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: p)
    }
    public static func readBytes(_ p: String, limit: Int? = nil) -> [UInt8]? {
        guard let fh = FileHandle(forReadingAtPath: p) else { return nil }
        defer { try? fh.close() }
        let d = (try? limit.map { try fh.read(upToCount: $0) ?? Data() } ?? fh.readToEnd() ?? Data()) ?? Data()
        return [UInt8](d)
    }

    /// os.listdir: raw readdir order (the order matters for action logs and the D3D12 scan), without . and ..
    public static func listdir(_ p: String) throws -> [String] {
        guard let d = opendir(p) else { throw OSErr.errno(Foundation.errno, p) }
        defer { closedir(d) }
        var out: [String] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: &e.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." { out.append(name) }
        }
        return out
    }

    // MARK: mutations (throw OSErr)
    public static func makedirs(_ p: String) throws {
        if isDir(p) { return }
        let parent = dirname(p)
        if !parent.isEmpty && parent != p && !isDir(parent) { try makedirs(parent) }
        if Darwin.mkdir(p, 0o777) != 0 && !(Foundation.errno == EEXIST && isDir(p)) { throw OSErr.errno(Foundation.errno, p) }
    }
    public static func mkdir(_ p: String) throws {
        if Darwin.mkdir(p, 0o777) != 0 { throw OSErr.errno(Foundation.errno, p) }
    }
    public static func unlink(_ p: String) throws {
        if Darwin.unlink(p) != 0 { throw OSErr.errno(Foundation.errno, p) }
    }
    public static func rmdir(_ p: String) throws {
        if Darwin.rmdir(p) != 0 { throw OSErr.errno(Foundation.errno, p) }
    }
    public static func rename(_ s: String, _ d: String) throws {
        if Darwin.rename(s, d) != 0 { throw OSErr.errno(Foundation.errno, s) }
    }
    public static func symlink(_ target: String, _ path: String) throws {
        if Darwin.symlink(target, path) != 0 { throw OSErr.errno(Foundation.errno, path) }
    }
    /// shutil.copy2 for a single file (data + mode + times); overwrites.
    public static func copy2(_ s: String, _ d: String) throws {
        if copyfile(s, d, nil, copyfile_flags_t(COPYFILE_ALL)) != 0 { throw OSErr.errno(Foundation.errno, s) }
    }
    /// shutil.move: a destination directory receives the source inside it; rename, else copy + delete.
    public static func move(_ s: String, _ d: String) throws {
        var real = d
        if isDir(d) {
            real = join(d, basename(s.hasSuffix("/") ? String(s.dropLast()) : s))
            if lexists(real) { throw OSErr("Destination path '\(real)' already exists") }
        }
        if Darwin.rename(s, real) == 0 { return }
        let code = Foundation.errno
        guard code == EXDEV else { throw OSErr.errno(code, s) }
        do {
            try FileManager.default.copyItem(atPath: s, toPath: real)
            try FileManager.default.removeItem(atPath: s)
        } catch { throw OSErr("\(error)") }
    }

    // MARK: os.path string functions
    public static func join(_ a: String, _ rest: String...) -> String { joinList(a, rest) }
    public static func joinList(_ a: String, _ rest: [String]) -> String {
        var path = a
        for b in rest {
            if b.hasPrefix("/") { path = b }
            else if path.isEmpty || path.hasSuffix("/") { path += b }
            else { path += "/" + b }
        }
        return path
    }
    public static func basename(_ p: String) -> String {
        if let i = p.lastIndex(of: "/") { return String(p[p.index(after: i)...]) }
        return p
    }
    public static func dirname(_ p: String) -> String {
        guard let i = p.lastIndex(of: "/") else { return "" }
        var head = String(p[...i])
        if !head.allSatisfy({ $0 == "/" }) {
            while head.hasSuffix("/") { head.removeLast() }
        }
        return head
    }
    public static func normpath(_ path: String) -> String {
        if path.isEmpty { return "." }
        var initial = 0
        if path.hasPrefix("/") { initial = 1; if path.hasPrefix("//") && !path.hasPrefix("///") { initial = 2 } }
        var comps: [String] = []
        for c in path.split(separator: "/", omittingEmptySubsequences: true) {
            if c == "." { continue }
            if c != ".." || (initial == 0 && comps.isEmpty) || (comps.last == "..") { comps.append(String(c)) }
            else if !comps.isEmpty { comps.removeLast() }
        }
        let s = comps.joined(separator: "/")
        let out = String(repeating: "/", count: initial) + s
        return out.isEmpty ? "." : out
    }
    public static func cwd() -> String {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        return getcwd(&buf, buf.count) != nil ? String(cString: buf) : "/"
    }
    public static func abspath(_ p: String) -> String { normpath(p.hasPrefix("/") ? p : join(cwd(), p)) }

    /// os.path.realpath (non-strict): resolves symlinks as far as the path exists.
    public static func realpath(_ path: String) -> String {
        let p = path.hasPrefix("/") ? path : join(cwd(), path)
        var queue = p.split(separator: "/", omittingEmptySubsequences: true).map(String.init).reversed().map { $0 }
        var stack: [String] = []
        var links = 0
        while let comp = queue.popLast() {
            if comp == "." { continue }
            if comp == ".." { if !stack.isEmpty { stack.removeLast() }; continue }
            let cand = "/" + (stack + [comp]).joined(separator: "/")
            if isLink(cand), let t = readlink(cand), links < 40 {
                links += 1
                if t.hasPrefix("/") { stack = [] }
                queue.append(contentsOf: t.split(separator: "/", omittingEmptySubsequences: true).map(String.init).reversed())
            } else {
                stack.append(comp)
            }
        }
        return "/" + stack.joined(separator: "/")
    }
    public static func relpath(_ path: String, start: String) -> String {
        let a = abspath(path).split(separator: "/").map(String.init)
        let b = abspath(start).split(separator: "/").map(String.init)
        var i = 0
        while i < a.count && i < b.count && a[i] == b[i] { i += 1 }
        let parts = Array(repeating: "..", count: b.count - i) + a[i...]
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }
}

extension String {
    /// Strips every trailing occurrence of a single character.
    func rstrip(_ c: Character) -> String {
        var s = self
        while s.last == c { s.removeLast() }
        return s
    }
}
