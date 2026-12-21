import Foundation

/// How Gluon.app opens a program of a game's Windows: it runs `gluon runprogram <host path> [args...]` with the
/// variables Steam gives a game, and the launcher does the rest (`Verb.runProgram`). This type is the single owner of
/// those variable names, so the app never spells them, and of the program's log.
public enum ProgramRun {
    /// The verb, as the app passes it to the launcher.
    public static let verb = Verb.runProgram.rawValue

    /// The program's log, beside the game's `last-run.log` and replacing the previous program's.
    public static let logName = "last-program.log"

    public static func logPath(appSupport: String) -> String { FileSystem.join(appSupport, logName) }

    /// What the launcher reads of a game's environment, for the game `appId` installed in `installPath` whose Steam
    /// data folder is `compatData`. The launcher finds the Steam client itself (`EnvBuilder`). Nothing here lets a
    /// program reach Steam's overlay or services: that is the game's, through Steam.
    public static func environment(appId: String, compatData: String, installPath: String) -> [String: String] {
        [EnvKey.steamAppId: appId, EnvKey.steamGameId: appId, EnvKey.steamCompatDataPath: compatData,
         EnvKey.steamCompatInstallPath: installPath]
    }

    /// What the app passes on from its own environment: the user's session (home, login, language, temporary folder,
    /// search path) and the variables that say where Gluon's own files are, which the launcher and the app must
    /// agree on. Nothing else, so a variable of the shell the app was started from (`GLUON_VARIANT`,
    /// `GLUON_RUNTIME_ROOT`, a backend, `WINEDEBUG`, `DYLD_*`) cannot move a program off the game's runtime or
    /// settings.
    public static func passesOn(_ key: String) -> Bool {
        sessionKeys.contains(key) || key.hasPrefix("LC_") || gluonLocationKeys.contains(key)
    }

    private static let sessionKeys: Set<String> = [EnvKey.home, "PATH", "USER", "LOGNAME", "LANG", "TMPDIR",
                                                   "__CF_USER_TEXT_ENCODING"]
    private static let gluonLocationKeys: Set<String> = [EnvKey.appSupport, EnvKey.gptkDir, EnvKey.steamPath,
                                                         EnvKey.steamStatusFile]
}
