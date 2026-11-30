import Foundation

/// Heuristic D3D12 detection by file names (no PE parsing), cached under ~/Library/Caches/gluon/d3d12/<appid>.json.
public enum D3D12Detector {
    static func hint(_ name: String) -> Bool {
        let l = name.lowercased()
        return l.contains("dx12") || l.contains("d3d12") || l.contains("d3d_12")
    }

    /// regex DefaultGraphicsRHI\s*=\s*DefaultGraphicsRHI_DX12 (ASCII case-insensitive) over bytes.
    static func matchesUEDx12(_ bytes: [UInt8]) -> Bool {
        func lower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? b + 32 : b }
        func isWS(_ b: UInt8) -> Bool { b == 32 || (b >= 9 && b <= 13) }
        let a = Array("defaultgraphicsrhi".utf8), b = Array("defaultgraphicsrhi_dx12".utf8)
        let n = bytes.count
        var i = 0
        while i + a.count <= n {
            var k = 0
            while k < a.count && lower(bytes[i + k]) == a[k] { k += 1 }
            if k == a.count {
                var j = i + a.count
                while j < n && isWS(bytes[j]) { j += 1 }
                if j < n && bytes[j] == 61 {
                    j += 1
                    while j < n && isWS(bytes[j]) { j += 1 }
                    if j + b.count <= n {
                        var m = 0
                        while m < b.count && lower(bytes[j + m]) == b[m] { m += 1 }
                        if m == b.count { return true }
                    }
                }
            }
            i += 1
        }
        return false
    }

    /// The Steam install directory (steamapps/common/<game>) that contains exe, else the exe's own directory.
    public static func gameRoot(_ exe: String) -> String {
        let parts = FS.abspath(exe).components(separatedBy: "/")
        let low = parts.map { $0.lowercased() }
        if low.dropLast(2).contains("common") && low.contains("steamapps"), let i = low.lastIndex(of: "common") {
            if i + 1 < parts.count - 1 { return parts[...(i + 1)].joined(separator: "/") }
        }
        return FS.dirname(FS.abspath(exe))
    }

    /// Looks at file names only: the exe directory name, any file or directory called *dx12* / *d3d12* up to
    /// maxDepth levels (os.walk order), and a UE Config/*.ini with DefaultGraphicsRHI=DefaultGraphicsRHI_DX12.
    public static func scan(exe: String, maxDepth: Int = 5, maxEntries: Int = 30000) -> String {
        if hint(FS.basename(FS.dirname(exe))) { return "exe directory name" }
        let root = gameRoot(exe)
        var seen = 0
        let baseDepth = root.rstrip("/").filter { $0 == "/" }.count
        var stack = [root]
        while let top = stack.popLast() {
            guard let entries = try? FS.listdir(top) else { continue }
            var dirs: [String] = [], files: [String] = []
            for name in entries { if FS.isDir(FS.join(top, name)) { dirs.append(name) } else { files.append(name) } }
            let depth = top.filter { $0 == "/" }.count - baseDepth
            if depth >= maxDepth { dirs = [] }
            for name in dirs + files {
                seen += 1
                if hint(name) { return "\(FS.relpath(top, start: root))/\(name)" }
            }
            if FS.basename(top).lowercased() == "config" {
                for name in files where name.lowercased().hasSuffix(".ini") {
                    if let b = FS.readBytes(FS.join(top, name), limit: 1 << 20), matchesUEDx12(b) {
                        return "\(FS.relpath(top, start: root))/\(name) sets DefaultGraphicsRHI_DX12"
                    }
                }
            }
            if seen > maxEntries { break }
            for d in dirs.reversed() where !FS.isLink(FS.join(top, d)) { stack.append(FS.join(top, d)) }
        }
        return ""
    }

    static func jsonString(_ s: String) -> String {
        var o = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            case "\u{08}": o += "\\b"
            case "\u{0C}": o += "\\f"
            default:
                if u.value < 0x20 || u.value > 0x7E {
                    for cu in String(u).utf16 { o += String(format: "\\u%04x", cu) }
                } else { o.unicodeScalars.append(u) }
            }
        }
        return o + "\""
    }

    /// Cached scan: keyed on the exe path and the mtimes of the install root and the exe.
    public static func detect(ctx: Context, env: [String: String], exe: String, ops: Ops) -> String {
        let app = Context.appId(env)
        let root = gameRoot(exe)
        guard let m1 = FS.mtime(root), let m2 = FS.mtime(exe) else { return "" }
        let absExe = FS.abspath(exe)
        let cache = FS.join(ctx.expand("Library/Caches/gluon/d3d12"), (app.isEmpty ? "default" : app) + ".json")
        if let b = FS.readBytes(cache),
           let obj = try? JSONSerialization.jsonObject(with: Data(b)) as? [String: Any],
           let key = obj["key"] as? [Any], key.count == 3,
           key[0] as? String == absExe, (key[1] as? NSNumber)?.doubleValue == m1, (key[2] as? NSNumber)?.doubleValue == m2 {
            return obj["reason"] as? String ?? ""
        }
        let reason = scan(exe: exe)
        if ops.dryRun { ops.note("write \(cache)"); return reason }
        do {
            try FS.makedirs(FS.dirname(cache))
            let text = "{\"key\": [\(jsonString(absExe)), \(m1), \(m2)], \"reason\": \(jsonString(reason))}"
            try Data(text.utf8).write(to: URL(fileURLWithPath: cache))
        } catch {}
        return reason
    }
}
