import Foundation

/// Offline edit of the "CompatToolMapping" block in Steam's config.vdf.
/// Only the touched lines change; the rest of the file stays byte-identical.
public enum SteamCompatMap {
    public struct Options {
        public var config: String
        public var backupDir: String
        public var renames: [String: String] = [:]
        public var setDefault: String?
        /// Removes the global default ("0" entry) only when it points to this tool; any other default is left alone.
        public var unsetDefault: String?

        public init(config: String, backupDir: String, renames: [String: String] = [:], setDefault: String? = nil,
                    unsetDefault: String? = nil) {
            self.config = config
            self.backupDir = backupDir
            self.renames = renames
            self.setDefault = setDefault
            self.unsetDefault = unsetDefault
        }
    }

    public struct Failure: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }
    public struct Result { public var changes: [String]; public var backup: String? }

    /// Where config.vdf is, relative to Steam's Application Support folder.
    public static let configPath = "config/config.vdf"
    /// The block of config.vdf that maps app ids to compatibility tools.
    public static let mappingBlock = "CompatToolMapping"
    /// App id of the global Steam Play default and the priority Steam gives a tool picked there.
    public static let globalDefaultAppID = "0"
    private static let globalDefaultPriority = "75"
    private static let blockName = "\"\(mappingBlock)\""
    /// The section of config.vdf that holds the mapping block.
    private static let steamSection = ["InstallConfigStore", "Software", "Valve", "Steam"]

    // MARK: Effects

    /// Reads, edits, backs up and writes config.vdf. Returns no changes when there was nothing to do. The caller makes
    /// sure Steam is not running: it rewrites config.vdf on exit.
    public static func run(_ options: Options, stamp: String? = nil) throws -> Result {
        guard let bytes = FileSystem.readBytes(options.config), let text = String(bytes: bytes, encoding: .utf8) else {
            throw Failure(message: "cannot read \(options.config)")
        }
        let (newText, changes) = try edit(text: text, renames: options.renames, setDefault: options.setDefault,
                                          unsetDefault: options.unsetDefault, config: options.config)
        if changes.isEmpty { return Result(changes: [], backup: nil) }
        try FileSystem.createDirectories(options.backupDir)
        let backup = FileSystem.join(options.backupDir, "config.vdf.\(stamp ?? Ops.currentStamp())")
        try FileSystem.copyFile(options.config, backup)
        try Data(newText.utf8).write(to: URL(fileURLWithPath: options.config))
        return Result(changes: changes, backup: backup)
    }

    // MARK: Pure edit

    /// Applies the edit in memory: returns the new text and the change descriptions. Steam writes the mapping block only
    /// once a tool was chosen, so without one there is nothing to rename or remove, and setting the default creates it.
    static func edit(text: String, renames: [String: String], setDefault: String?, unsetDefault: String? = nil,
                     config: String) throws -> (text: String, changes: [String]) {
        var lines = text.components(separatedBy: "\n")
        let wantedDefault = setDefault.flatMap { $0.isEmpty ? nil : $0 }
        let existing = lines.firstIndex { trimmed($0) == blockName }
        if existing == nil, wantedDefault == nil { return (text, []) }
        guard let start = existing ?? insertMappingBlock(&lines) else {
            throw Failure(message: "no \(steamSection.joined(separator: "/")) section in \(config)")
        }
        guard let end = closingBrace(lines, from: start + 1, upTo: lines.count) else {
            throw Failure(message: "unterminated \(mappingBlock) block in \(config)")
        }
        let indent = leadingTabs(lines[start])

        var changes = renameTools(&lines, in: (start + 2)..<max(start + 2, end), indent: indent,
                                  options: RenameOptions(renames: renames, setDefault: wantedDefault))
        if let tool = wantedDefault {
            if !changes.hasGlobalDefault {
                insertGlobalDefault(&lines, at: start + 2, indent: indent, tool: tool)
                changes.descriptions.append("app 0: (new) -> \(tool) priority \(globalDefaultPriority)")
            }
        } else if let tool = unsetDefault, !tool.isEmpty,
                  removeDefaultBlock(&lines, from: start + 1, to: end, indent: indent, tool: tool) {
            changes.descriptions.append("app 0: \(tool) -> (removed)")
        }
        return (lines.joined(separator: "\n"), changes.descriptions)
    }

    private struct RenameOptions {
        let renames: [String: String]
        let setDefault: String?
    }

    private struct Changes {
        var descriptions: [String] = []
        var hasGlobalDefault = false
    }

    /// Renames every mapped tool named in `renames`; the global default entry takes `setDefault` when given.
    private static func renameTools(_ lines: inout [String], in range: Range<Int>, indent: Int,
                                    options: RenameOptions) -> Changes {
        var changes = Changes()
        var currentApp: String?
        for index in range {
            if let id = appId(lines[index]), leadingTabs(lines[index]) == indent + 1 {
                currentApp = id
                changes.hasGlobalDefault = changes.hasGlobalDefault || id == globalDefaultAppID
            }
            guard let (prefix, old) = nameLine(lines[index]), let app = currentApp else { continue }
            let new: String
            if app == globalDefaultAppID, let tool = options.setDefault {
                new = tool
            } else {
                new = options.renames[old] ?? old
            }
            if new != old {
                lines[index] = "\(prefix)\"\(new)\""
                changes.descriptions.append("app \(app): \(old) -> \(new)")
            }
        }
        return changes
    }

    /// Adds an empty mapping block to Steam's section. Returns the line of its name, or nil without that section.
    private static func insertMappingBlock(_ lines: inout [String]) -> Int? {
        guard let brace = openingBrace(of: steamSection, in: lines) else { return nil }
        let outer = String(repeating: "\t", count: leadingTabs(lines[brace]) + 1)
        lines.insert(contentsOf: [outer + blockName, outer + "{", outer + "}"], at: brace + 1)
        return brace + 1
    }

    private static func insertGlobalDefault(_ lines: inout [String], at index: Int, indent: Int, tool: String) {
        let outer = String(repeating: "\t", count: indent) + "\t"
        let block = [outer + "\"\(globalDefaultAppID)\"", outer + "{", outer + "\t\"name\"\t\t\"\(tool)\"",
                     outer + "\t\"config\"\t\t\"\"", outer + "\t\"priority\"\t\t\"\(globalDefaultPriority)\"",
                     outer + "}"]
        lines.insert(contentsOf: block, at: index)
    }

    /// Deletes the `"0" { ... }` entry inside the mapping block when its name is `tool`.
    /// Returns whether it removed anything.
    static func removeDefaultBlock(_ lines: inout [String], from: Int, to: Int, indent: Int, tool: String) -> Bool {
        guard let zero = (from..<to).first(where: {
                  appId(lines[$0]) == globalDefaultAppID && leadingTabs(lines[$0]) == indent + 1 }),
              zero + 1 < to, trimmed(lines[zero + 1]) == "{",
              let close = closingBrace(lines, from: zero + 1, upTo: to) else { return false }
        var name: String?
        for index in (zero + 2)..<close {
            if let line = nameLine(lines[index]) { name = line.1; break }
        }
        guard name == tool else { return false }
        lines.removeSubrange(zero...close)
        return true
    }

    // MARK: Line parsing

    /// Index of the `{` that opens the section at `path`; as in Steam, the case of the names does not matter.
    private static func openingBrace(of path: [String], in lines: [String]) -> Int? {
        let wanted = path.map { "\"\($0.lowercased())\"" }
        var open: [String] = []
        var name = ""
        for (index, line) in lines.enumerated() {
            switch trimmed(line) {
            case "{":
                open.append(name)
                if open == wanted { return index }
            case "}":
                _ = open.popLast()
            case let other:
                name = other.lowercased()
            }
        }
        return nil
    }

    /// Index of the `}` that closes the first `{` found at or after `from` (searching below `limit`).
    private static func closingBrace(_ lines: [String], from: Int, upTo limit: Int) -> Int? {
        var depth = 0
        for index in from..<limit {
            let line = trimmed(lines[index])
            if line == "{" {
                depth += 1
            } else if line == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    private static func isSpace(_ c: Character) -> Bool { c.isWhitespace || c.isNewline }
    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func leadingTabs(_ s: String) -> Int { s.prefix { $0 == "\t" }.count }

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
        let keyword = "\"name\""
        guard rest.hasPrefix(keyword) else { return nil }
        rest = rest.dropFirst(keyword.count)
        let separatorTabs = rest.prefix { $0 == "\t" }.count
        guard separatorTabs > 0 else { return nil }
        rest = rest.dropFirst(separatorTabs)
        guard rest.first == "\"" else { return nil }
        rest = rest.dropFirst()
        let value = rest.prefix { $0 != "\"" }
        rest = rest.dropFirst(value.count)
        guard rest.first == "\"", rest.dropFirst().allSatisfy(isSpace) else { return nil }
        return (String(line.prefix(tabs + keyword.count + separatorTabs)), String(value))
    }
}
