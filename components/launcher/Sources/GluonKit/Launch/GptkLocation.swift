import Foundation

/// Where the user's own Game Porting Toolkit is imported to and looked for, for the launcher and the app alike. It
/// lives in Gluon's data folder for every runtime, because a runtime is replaced as a whole when it updates.
public enum GptkLocation {
    /// The folder in Gluon's app-support folder that holds the toolkit.
    public static let appSupportFolder = "gptk"

    /// The toolkit's folder, imported or not: $GLUON_GPTK_DIR, else `<appSupport>/gptk`.
    public static func path(env: [String: String], appSupport: String) -> String {
        env.nonEmpty(EnvKey.gptkDir) ?? FileSystem.join(appSupport, appSupportFolder)
    }

    /// The imported toolkit's folder, or nil when nothing is imported.
    public static func find(env: [String: String], appSupport: String) -> String? {
        let dir = path(env: env, appSupport: appSupport)
        return isImported(at: dir) ? dir : nil
    }

    /// `dir` is a folder with something in it; an import that failed half way can leave an empty one.
    public static func isImported(at dir: String) -> Bool {
        ((try? FileSystem.directoryEntries(dir)) ?? []).contains { !$0.hasPrefix(".") }
    }
}
