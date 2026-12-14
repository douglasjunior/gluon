/// GLUON_DRY_RUN=1 output: the runtime and the rule that chose it, the final environment (selected keys, sorted),
/// command line, cwd, log path and the prefix actions the launcher WOULD perform.
struct DryRunReport {
    /// Environment keys worth showing, by prefix.
    private static let shownPrefixes = ["GLUON_", "WINE", "DXMT_", "DYLD_", "STEAM_", "VK_", "MTL_", "LMISXH_"]

    var variant: WineVariant
    var source: VariantResolver.Source
    var runtime: String
    var env: [String: String]
    var cmd: [String]
    var actions: [String]
    /// nil: the command inherits the launcher's working directory.
    var cwd: String?
    /// nil: the command's output is not logged.
    var log: String?

    init(ctx: Context, env: [String: String], cmd: [String], actions: [String]) {
        variant = ctx.variant
        source = ctx.variantSource
        runtime = ctx.root
        self.env = env
        self.cmd = cmd
        self.actions = actions
    }

    var text: String {
        var lines = ["== runtime ==", "\(variant.rawValue) (\(source.description))", runtime, "== env =="]
        // Byte order, independent of the locale.
        let keys = env.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        for key in keys where Self.shownPrefixes.contains(where: { key.hasPrefix($0) }) {
            lines.append("\(key)=\(env[key]!)")
        }
        lines.append("== cmd ==")
        lines += cmd
        lines += ["== cwd ==", cwd ?? "(inherit)", "== log ==", log ?? "(none)", "== actions =="]
        lines += actions
        return lines.joined(separator: "\n") + "\n"
    }
}
