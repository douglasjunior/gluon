import Foundation

/// Heuristic D3D12 detection by file names (no PE parsing), cached under ~/Library/Caches/gluon/d3d12/<appid>.json.
enum D3D12Detector {
    private static let maxIniBytes = 1 << 20

    // MARK: Scan

    /// Looks at file names only: the exe directory name, any file or directory called *dx12* / *d3d12* up to
    /// maxDepth levels (depth first, in directory listing order), and a UE Config/*.ini with DefaultGraphicsRHI=DefaultGraphicsRHI_DX12.
    /// Returns the reason it looks like D3D12, or "" when nothing does.
    static func scan(exe: String, maxDepth: Int = 5, maxEntries: Int = 30000) -> String {
        if hint(FileSystem.basename(FileSystem.dirname(exe))) { return "exe directory name" }
        let root = gameRoot(exe)
        var seen = 0
        let baseDepth = root.rstrip("/").filter { $0 == "/" }.count
        var stack = [root]
        while let top = stack.popLast() {
            guard let entries = try? FileSystem.listdir(top) else { continue }
            var dirs: [String] = [], files: [String] = []
            for name in entries {
                if FileSystem.isDir(FileSystem.join(top, name)) { dirs.append(name) } else { files.append(name) }
            }
            let depth = top.filter { $0 == "/" }.count - baseDepth
            if depth >= maxDepth { dirs = [] }
            for name in dirs + files {
                seen += 1
                if hint(name) { return "\(FileSystem.relpath(top, start: root))/\(name)" }
            }
            if let iniReason = unrealIniReason(directory: top, root: root, files: files) { return iniReason }
            if seen > maxEntries { break }
            for dir in dirs.reversed() where !FileSystem.isLink(FileSystem.join(top, dir)) {
                stack.append(FileSystem.join(top, dir))
            }
        }
        return ""
    }

    private static func unrealIniReason(directory: String, root: String, files: [String]) -> String? {
        guard FileSystem.basename(directory).lowercased() == "config" else { return nil }
        for name in files where name.lowercased().hasSuffix(".ini") {
            let iniPath = FileSystem.join(directory, name)
            if let bytes = FileSystem.readBytes(iniPath, limit: maxIniBytes), matchesUEDx12(bytes) {
                return "\(FileSystem.relpath(directory, start: root))/\(name) sets DefaultGraphicsRHI_DX12"
            }
        }
        return nil
    }

    // MARK: Cached detection

    /// Cached scan: keyed on the exe path and the mtimes of the install root and the exe.
    static func detect(ctx: Context, env: [String: String], exe: String, ops: Ops) -> String {
        let appId = Context.appId(env)
        let root = gameRoot(exe)
        guard let rootMtime = FileSystem.mtime(root), let exeMtime = FileSystem.mtime(exe) else { return "" }
        let absoluteExe = FileSystem.abspath(exe)
        let key = CacheKey(exe: absoluteExe, rootMtime: rootMtime, exeMtime: exeMtime)
        let cache = FileSystem.join(ctx.cacheDir, "d3d12", (appId.isEmpty ? "default" : appId) + ".json")
        if let reason = readCache(cache, key: key) { return reason }
        let reason = scan(exe: exe)
        if ops.dryRun {
            ops.note("write \(cache)")
            return reason
        }
        writeCache(cache, key: key, reason: reason)
        return reason
    }

    private struct CacheKey {
        var exe: String
        var rootMtime: Double
        var exeMtime: Double
    }

    private static func readCache(_ path: String, key: CacheKey) -> String? {
        guard let bytes = FileSystem.readBytes(path),
              let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
              let stored = object["key"] as? [Any], stored.count == 3,
              stored[0] as? String == key.exe,
              (stored[1] as? NSNumber)?.doubleValue == key.rootMtime,
              (stored[2] as? NSNumber)?.doubleValue == key.exeMtime
        else { return nil }
        return object["reason"] as? String ?? ""
    }

    /// A cache that cannot be written only costs a rescan next time.
    private static func writeCache(_ path: String, key: CacheKey, reason: String) {
        do {
            try FileSystem.makedirs(FileSystem.dirname(path))
            let text = "{\"key\": [\(JSONText.quote(key.exe)), \(key.rootMtime), \(key.exeMtime)], "
                + "\"reason\": \(JSONText.quote(reason))}"
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        } catch {
            return
        }
    }
}
