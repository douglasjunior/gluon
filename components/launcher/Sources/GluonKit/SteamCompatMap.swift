import Foundation

/// Offline edit of the "CompatToolMapping" block in Steam's config.vdf (port of scripts/steam-compat-map.py).
/// Only the touched lines change; the rest of the file stays byte-identical.
public enum SteamCompatMap {
    public struct Options {
        public var config: String
        public var backupDir: String
        public var renames: [String: String] = [:]
        public var setDefault: String?
        /// Removes the global default ("0" entry) only when it points to this tool; any other default is left alone.
        public var unsetDefault: String?
        public init(config: String, backupDir: String, renames: [String: String] = [:], setDefault: String? = nil, unsetDefault: String? = nil) {
            self.config = config
            self.backupDir = backupDir
            self.renames = renames
            self.setDefault = setDefault
            self.unsetDefault = unsetDefault
        }
    }
    public struct Failure: Error { public let message: String }
    public struct Result { public var changes: [String]; public var backup: String? }

    static func isSpace(_ c: Character) -> Bool { c.isWhitespace || c.isNewline }
    static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func leadingTabs(_ s: String) -> Int { s.prefix { $0 == "\t" }.count }

    /// ^\t*"(\d+)"\s*$
    static func appId(_ line: String) -> String? {
        var rest = Substring(line).drop { $0 == "\t" }
        guard rest.first == "\"" else { return nil }
        rest = rest.dropFirst()
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return nil }
        rest = rest.dropFirst(digits.count)
        guard rest.first == "\"" else { return nil }
        guard rest.dropFirst().allSatisfy(isSpace) else { return nil }
        return String(digits)
    }

    /// ^(\t*"name"\t+)"([^"]*)"\s*$  -> (group 1, group 2)
    static func nameLine(_ line: String) -> (String, String)? {
        let tabs = leadingTabs(line)
        var rest = Substring(line).dropFirst(tabs)
        guard rest.hasPrefix("\"name\"") else { return nil }
        rest = rest.dropFirst(6)
        let t = rest.prefix { $0 == "\t" }.count
        guard t > 0 else { return nil }
        rest = rest.dropFirst(t)
        guard rest.first == "\"" else { return nil }
        rest = rest.dropFirst()
        let val = rest.prefix { $0 != "\"" }
        rest = rest.dropFirst(val.count)
        guard rest.first == "\"", rest.dropFirst().allSatisfy(isSpace) else { return nil }
        return (String(line.prefix(tabs + 6 + t)), String(val))
    }

    /// Applies the edit in memory: returns the new lines and the change descriptions.
    public static func edit(text: String, renames: [String: String], setDefault: String?, unsetDefault: String? = nil, config: String) throws -> (text: String, changes: [String]) {
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { trimmed($0) == "\"CompatToolMapping\"" }) else {
            throw Failure(message: "steam-compat-map: no CompatToolMapping block in \(config)")
        }
        var depth = 0
        var end: Int?
        var i = start + 1
        while i < lines.count {
            let s = trimmed(lines[i])
            if s == "{" { depth += 1 } else if s == "}" { depth -= 1; if depth == 0 { end = i; break } }
            i += 1
        }
        guard let endIdx = end else { throw Failure(message: "steam-compat-map: unterminated CompatToolMapping block in \(config)") }
        let indent = leadingTabs(lines[start])
        var changed: [String] = []
        var current: String?
        var zeroSeen = false
        var idx = start + 2
        while idx < endIdx {
            if let id = appId(lines[idx]), leadingTabs(lines[idx]) == indent + 1 {
                current = id
                zeroSeen = zeroSeen || id == "0"
            }
            if let (g1, old) = nameLine(lines[idx]), let cur = current {
                let new: String
                if cur == "0", let d = setDefault, !d.isEmpty { new = d } else { new = renames[old] ?? old }
                if new != old {
                    lines[idx] = "\(g1)\"\(new)\""
                    changed.append("app \(cur): \(old) -> \(new)")
                }
            }
            idx += 1
        }
        if let d = setDefault, !d.isEmpty, !zeroSeen {
            let i1 = String(repeating: "\t", count: indent) + "\t"
            let block = [i1 + "\"0\"", i1 + "{", i1 + "\t\"name\"\t\t\"\(d)\"", i1 + "\t\"config\"\t\t\"\"",
                         i1 + "\t\"priority\"\t\t\"75\"", i1 + "}"]
            lines.insert(contentsOf: block, at: start + 2)
            changed.append("app 0: (new) -> \(d) priority 75")
        }
        if let u = unsetDefault, !u.isEmpty, setDefault?.isEmpty ?? true,
           removeDefaultBlock(&lines, from: start + 1, to: endIdx, indent: indent, tool: u) {
            changed.append("app 0: \(u) -> (removed)")
        }
        return (lines.joined(separator: "\n"), changed)
    }

    /// Deletes the `"0" { ... }` entry inside the mapping block when its name is `tool`. Returns whether it removed anything.
    static func removeDefaultBlock(_ lines: inout [String], from: Int, to: Int, indent: Int, tool: String) -> Bool {
        guard let z = (from..<to).first(where: { appId(lines[$0]) == "0" && leadingTabs(lines[$0]) == indent + 1 }),
              z + 1 < to, trimmed(lines[z + 1]) == "{" else { return false }
        var depth = 0
        var close: Int?
        for i in (z + 1)..<to {
            let s = trimmed(lines[i])
            if s == "{" { depth += 1 } else if s == "}" { depth -= 1; if depth == 0 { close = i; break } }
        }
        guard let c = close else { return false }
        var name: String?
        for i in (z + 2)..<c { if let n = nameLine(lines[i]) { name = n.1; break } }
        guard name == tool else { return false }
        lines.removeSubrange(z...c)
        return true
    }

    /// Reads, edits, backs up and writes config.vdf. Returns nil changes when there was nothing to do.
    public static func run(_ o: Options, steamRunning: Bool, stamp: String? = nil) throws -> Result {
        if steamRunning {
            throw Failure(message: "steam-compat-map: Steam is running; quit it first (it rewrites config.vdf on exit).")
        }
        guard let bytes = FS.readBytes(o.config), let text = String(bytes: bytes, encoding: .utf8) else {
            throw Failure(message: "steam-compat-map: cannot read \(o.config)")
        }
        let (newText, changes) = try edit(text: text, renames: o.renames, setDefault: o.setDefault, unsetDefault: o.unsetDefault, config: o.config)
        if changes.isEmpty { return Result(changes: [], backup: nil) }
        try FS.makedirs(o.backupDir)
        let ops = Ops()
        let bak = FS.join(o.backupDir, "config.vdf.\(stamp ?? ops.stamp())")
        try FS.copy2(o.config, bak)
        try Data(newText.utf8).write(to: URL(fileURLWithPath: o.config))
        return Result(changes: changes, backup: bak)
    }

    public static func steamIsRunning() -> Bool { Spawn.run(["/usr/bin/pgrep", "-x", "steam_osx"], env: [:], quiet: true) == 0 }
}
