import Foundation

/// Minimal parser for Valve's text KeyValues format (config.vdf, appmanifest_*.acf, libraryfolders.vdf).
public enum VDF {
    public indirect enum Value {
        case string(String)
        case dict([String: Value])
    }

    private enum Token {
        case string(String)
        case blockStart
        case blockEnd
    }

    public static func parse(_ text: String) -> [String: Value] {
        let tokens = tokenize(text)
        var index = 0

        func block() -> [String: Value] {
            var result: [String: Value] = [:]
            while index < tokens.count {
                let token = tokens[index]
                if case .blockEnd = token {
                    index += 1
                    return result
                }
                guard case .string(let key) = token else {
                    index += 1
                    continue
                }
                index += 1
                guard index < tokens.count else { break }
                switch tokens[index] {
                case .blockStart:
                    index += 1
                    result[key] = .dict(block())
                case .string(let value):
                    result[key] = .string(value)
                    index += 1
                case .blockEnd:
                    break
                }
            }
            return result
        }
        return block()
    }

    /// Splits the text into quoted strings (with `\n` and `\x` escapes) and braces; everything else is ignored.
    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var inString = false
        var escaped = false
        for char in text {
            if inString {
                if escaped {
                    current.append(char == "n" ? "\n" : char)
                    escaped = false
                } else if char == "\\" {
                    escaped = true
                } else if char == "\"" {
                    tokens.append(.string(current))
                    current = ""
                    inString = false
                } else {
                    current.append(char)
                }
            } else if char == "\"" {
                inString = true
            } else if char == "{" {
                tokens.append(.blockStart)
            } else if char == "}" {
                tokens.append(.blockEnd)
            }
        }
        return tokens
    }

    /// Depth-first search for the first dictionary stored under `key` (case-insensitive).
    public static func find(_ key: String, in dict: [String: Value]) -> [String: Value]? {
        for (name, value) in dict {
            guard case .dict(let child) = value else { continue }
            if name.lowercased() == key.lowercased() { return child }
            if let found = find(key, in: child) { return found }
        }
        return nil
    }

    public static func string(_ key: String, _ dict: [String: Value]) -> String? {
        if case .string(let value)? = dict[key] { return value }
        return nil
    }
}
