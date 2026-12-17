import Foundation

/// Where a Direct3D 12 finding comes from.
enum D3D12Evidence: Equatable {
    /// The run itself asks for Direct3D 12: it cannot run without it.
    case launchArgument
    /// The install has Direct3D 12 files: the game uses it, but may also run another Direct3D version (a launcher that
    /// offers DX11 and DX12, an engine with both renderers).
    case installFiles
}

/// Decides whether a run is D3D12: the game's own Direct3D switch when its arguments have one (never cached), else a
/// heuristic scan of the install's file names (no PE parsing), cached under ~/Library/Caches/gluon/d3d12/<appid>.json.
enum D3D12Detector {
    private static let maxIniBytes = 1 << 20

    // MARK: Scan

    /// Looks at file names only: the exe directory name, any file or directory called *dx12* / *d3d12* up to
    /// maxDepth levels (depth first, in directory listing order), and an Unreal Engine Config/*.ini with
    /// DefaultGraphicsRHI=DefaultGraphicsRHI_DX12.
    /// Returns the reason it looks like D3D12, or "" when nothing does.
    static func scan(exe: String, maxDepth: Int = 5, maxEntries: Int = 30000) -> String {
        if hint(FileSystem.basename(FileSystem.dirname(exe))) { return "exe directory name" }
        let root = gameRoot(exe)
        var seen = 0
        let baseDepth = root.removingTrailing("/").filter { $0 == "/" }.count
        var stack = [root]
        while let top = stack.popLast() {
            guard let entries = try? FileSystem.directoryEntries(top) else { continue }
            var dirs: [String] = [], files: [String] = []
            for name in entries {
                if FileSystem.isDir(FileSystem.join(top, name)) { dirs.append(name) } else { files.append(name) }
            }
            let depth = top.filter { $0 == "/" }.count - baseDepth
            if depth >= maxDepth { dirs = [] }
            for name in dirs + files {
                seen += 1
                if hint(name) { return "\(FileSystem.relativePath(top, from: root))/\(name)" }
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
                return "\(FileSystem.relativePath(directory, from: root))/\(name) sets DefaultGraphicsRHI_DX12"
            }
        }
        return nil
    }

    // MARK: Decision

    /// Why a run looks like Direct3D 12, and how sure that is.
    struct Finding: Equatable {
        let reason: String
        let evidence: D3D12Evidence
    }

    /// Why this run is D3D12, or nil when it is not. The game's own arguments decide when they name a version (the
    /// same app id can run either per Steam launch option, so that answer is never cached, and the program need not
    /// exist on disk); otherwise the install's files decide, through the cache.
    static func finding(cacheDir: String, env: [String: String], program: String, arguments: ArraySlice<String>,
                        ops: Ops) -> Finding? {
        switch rendererRequest(in: arguments) {
        case .direct3D12(let argument): return Finding(reason: "launch argument \(argument)", evidence: .launchArgument)
        case .direct3D11: return nil
        case nil:
            guard FileSystem.isFile(program) else { return nil }
            let reason = detect(cacheDir: cacheDir, env: env, exe: program, ops: ops)
            return reason.isEmpty ? nil : Finding(reason: reason, evidence: .installFiles)
        }
    }

    // MARK: Cached detection

    /// Cached file scan: keyed on the exe path and the mtimes of the install root and the exe.
    static func detect(cacheDir: String, env: [String: String], exe: String, ops: Ops) -> String {
        let appId = Context.appId(env)
        let root = gameRoot(exe)
        guard let rootMtime = FileSystem.mtime(root), let exeMtime = FileSystem.mtime(exe) else { return "" }
        let absoluteExe = FileSystem.absolutePath(exe)
        var entry = CacheEntry(exe: absoluteExe, rootMtime: rootMtime, exeMtime: exeMtime, reason: "")
        let cache = FileSystem.join(cacheDir, "d3d12", (appId.isEmpty ? "default" : appId) + ".json")
        if let reason = readCache(cache, matching: entry) { return reason }
        entry.reason = scan(exe: exe)
        if ops.dryRun {
            ops.note("write \(cache)")
        } else {
            writeCache(cache, entry: entry)
        }
        return entry.reason
    }

    /// The cache file: the scan result for one exe, valid while the exe path and both mtimes are unchanged.
    private struct CacheEntry: Codable {
        var exe: String
        var rootMtime: Double
        var exeMtime: Double
        var reason: String
    }

    private static func readCache(_ path: String, matching key: CacheEntry) -> String? {
        guard let bytes = FileSystem.readBytes(path),
              let stored = try? JSONDecoder().decode(CacheEntry.self, from: Data(bytes)),
              stored.exe == key.exe, stored.rootMtime == key.rootMtime, stored.exeMtime == key.exeMtime
        else { return nil }
        return stored.reason
    }

    /// A cache that cannot be written only costs a rescan next time.
    private static func writeCache(_ path: String, entry: CacheEntry) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(entry) else { return }
        try? FileSystem.createDirectories(FileSystem.dirname(path))
        try? data.write(to: URL(fileURLWithPath: path))
    }
}
