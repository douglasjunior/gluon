import Foundation

/// Minimal parser for Valve's text KeyValues format (config.vdf, appmanifest_*.acf, libraryfolders.vdf).
public enum VDF {
    public indirect enum Value { case string(String), dict([String: Value]) }

    public static func parse(_ text: String) -> [String: Value] {
        var tokens: [String] = []
        var cur = ""
        var inStr = false
        var esc = false
        for ch in text {
            if inStr {
                if esc { cur.append(ch == "n" ? "\n" : ch); esc = false }
                else if ch == "\\" { esc = true }
                else if ch == "\"" { tokens.append("s" + cur); cur = ""; inStr = false }
                else { cur.append(ch) }
            } else if ch == "\"" { inStr = true }
            else if ch == "{" || ch == "}" { tokens.append(String(ch)) }
        }
        var i = 0
        func block() -> [String: Value] {
            var d: [String: Value] = [:]
            while i < tokens.count {
                let t = tokens[i]
                if t == "}" { i += 1; return d }
                guard t.hasPrefix("s") else { i += 1; continue }
                let key = String(t.dropFirst()); i += 1
                guard i < tokens.count else { break }
                if tokens[i] == "{" { i += 1; d[key] = .dict(block()) }
                else if tokens[i].hasPrefix("s") { d[key] = .string(String(tokens[i].dropFirst())); i += 1 }
            }
            return d
        }
        return block()
    }

    /// Depth-first search for the first dictionary stored under `key`.
    public static func find(_ key: String, in dict: [String: Value]) -> [String: Value]? {
        for (k, v) in dict {
            guard case .dict(let d) = v else { continue }
            if k.lowercased() == key.lowercased() { return d }
            if let r = find(key, in: d) { return r }
        }
        return nil
    }

    public static func string(_ key: String, _ d: [String: Value]) -> String? {
        if case .string(let s)? = d[key] { return s }
        return nil
    }
}
