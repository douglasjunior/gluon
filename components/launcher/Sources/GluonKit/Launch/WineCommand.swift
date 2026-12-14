/// Pure construction of the command lines the launcher executes.
enum WineCommand {
    private static let dyldKeys = [EnvKey.dyldFallbackLibraryPath, EnvKey.dyldFallbackFrameworkPath]

    /// `<root>/bin/wine`, wrapped in `arch -x86_64` when Wine runs under Rosetta. /usr/bin/arch is SIP-protected and
    /// strips DYLD_* variables, so they are re-applied through env after it.
    static func wine(root: String, env: [String: String], translation: WineVariant.Translation) -> [String] {
        let wine = [FileSystem.join(root, "bin", "wine")]
        guard translation == .rosetta else { return wine }
        let dyld = dyldKeys.compactMap { key in env[key].map { "\(key)=\($0)" } }
        return ["/usr/bin/arch", "-x86_64", "/usr/bin/env"] + dyld + wine
    }

    /// Wine behind Steam's bridge (when shipped), so the game sees a running Steam client.
    static func bridged(wine: [String], bridge: String?, args: [String]) -> [String] {
        wine + (bridge.map { [$0] } ?? []) + args
    }
}
