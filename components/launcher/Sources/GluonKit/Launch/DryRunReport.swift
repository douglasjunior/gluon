/// GLUON_DRY_RUN=1 output: the final environment (selected keys, sorted), command line, cwd, log path and the
/// prefix actions the launcher WOULD perform.
enum DryRunReport {
    /// Environment keys worth showing, by prefix.
    private static let shownPrefixes = ["GLUON_", "WINE", "DXMT_", "DYLD_", "STEAM_", "NOTPROTON_", "VK_", "MTL_"]

    static func render(env: [String: String], cmd: [String], cwd: String?, log: String?, actions: [String]) -> String {
        var lines = ["== env =="]
        // Byte order, like Python's sorted() on str keys.
        let keys = env.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        for key in keys where shownPrefixes.contains(where: { key.hasPrefix($0) }) {
            lines.append("\(key)=\(env[key]!)")
        }
        lines.append("== cmd ==")
        lines += cmd
        let shownCwd = cwd?.isEmpty == false ? cwd! : "(inherit)"
        lines += ["== cwd ==", shownCwd, "== log ==", log ?? "(none)", "== actions =="]
        lines += actions
        return lines.joined(separator: "\n") + "\n"
    }
}
