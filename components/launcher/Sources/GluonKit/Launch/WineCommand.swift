/// Pure construction of the command lines the launcher executes.
enum WineCommand {
    private static let dyldKeys = [EnvKey.dyldFallbackLibraryPath, EnvKey.dyldFallbackFrameworkPath]

    /// `<root>/bin/wine`, wrapped in `arch -x86_64` when Wine runs under Rosetta. With SIP enabled, /usr/bin/arch strips
    /// the fallback library and framework paths, so they are re-applied through env after it.
    static func wine(root: String, env: [String: String], translation: WineVariant.Translation) -> [String] {
        tool("wine", root: root, env: env, translation: translation)
    }

    /// The runtime's `wineserver -w`: returns when the prefix's server has ended, which is when its last program has.
    static func waitForServer(root: String, env: [String: String], translation: WineVariant.Translation) -> [String] {
        tool("wineserver", root: root, env: env, translation: translation) + ["-w"]
    }

    /// Wine's shell, as Windows' Start menu uses it: `start.exe /unix <host path> [args...]` opens a shortcut (its
    /// target, arguments and working directory), an executable or any file the way Windows would. Without /wait it
    /// returns once the program has started, whatever the file is.
    static func start(wine: [String], args: [String]) -> [String] {
        wine + ["start.exe", "/unix"] + args
    }

    private static func tool(_ name: String, root: String, env: [String: String],
                             translation: WineVariant.Translation) -> [String] {
        let tool = [FileSystem.join(root, "bin", name)]
        guard translation == .rosetta else { return tool }
        let dyld = dyldKeys.compactMap { key in env[key].map { "\(key)=\($0)" } }
        return ["/usr/bin/arch", "-x86_64", "/usr/bin/env"] + dyld + tool
    }

    /// Wine behind Steam's bridge (when shipped), so the game sees a running Steam client.
    static func bridged(wine: [String], bridge: String?, args: [String]) -> [String] {
        wine + (bridge.map { [$0] } ?? []) + args
    }
}
