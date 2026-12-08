import Foundation

/// Where the user's own Game Porting Toolkit is imported to and looked for, for the launcher and the app alike.
public enum GptkLocation {
    /// The folder in Gluon's app-support folder that an import into the signed app's runtime uses.
    public static let appSupportFolder = "gptk"

    /// The folder an import writes to: $GLUON_GPTK_DIR, else `<appSupport>/gptk` for a runtime staged inside the signed
    /// app (which must not change), else `<runtime>/lib/gptk`.
    public static func importDestination(runtime: String, env: [String: String], appSupport: String) -> String {
        if let override = env.nonEmpty(EnvKey.gptkDir) { return override }
        if FileSystem.isFile(FileSystem.join(runtime, "share", "gluon", "staged")) {
            return FileSystem.join(appSupport, appSupportFolder)
        }
        return FileSystem.join(runtime, "lib", "gptk")
    }

    /// The toolkit the launcher routes D3DMetal to: `find`, or `<runtime>/lib/gptk` when nothing is imported, so the
    /// DLL routing still has a path to name.
    public static func path(runtime: String, env: [String: String], appSupport: String) -> String {
        find(runtime: runtime, env: env, appSupport: appSupport) ?? FileSystem.join(runtime, "lib", "gptk")
    }

    /// The imported toolkit: the first of $GLUON_GPTK_DIR, `<runtime>/lib/gptk` and `<appSupport>/gptk` that is a
    /// folder with something in it (an import that failed half way can leave an empty one), or nil when none is.
    public static func find(runtime: String, env: [String: String], appSupport: String) -> String? {
        let candidates = [env.nonEmpty(EnvKey.gptkDir), FileSystem.join(runtime, "lib", "gptk"),
                          FileSystem.join(appSupport, appSupportFolder)]
        return candidates.compactMap { $0 }.first { dir in
            ((try? FileSystem.directoryEntries(dir)) ?? []).contains { !$0.hasPrefix(".") }
        }
    }
}
