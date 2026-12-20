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
    /// data folder is `compatData`. `steamClientDir` is the Steam client's folder holding `steamclient.dylib`, to give
    /// only when it is not in Steam's default location. Nothing here lets a program reach Steam's overlay or services:
    /// that is the game's, through Steam.
    public static func environment(appId: String, compatData: String, installPath: String,
                                   steamClientDir: String? = nil) -> [String: String] {
        var env = [EnvKey.steamAppId: appId, EnvKey.steamGameId: appId,
                   EnvKey.steamCompatDataPath: compatData, EnvKey.steamCompatInstallPath: installPath]
        if let steamClientDir { env[EnvKey.steamCompatClientInstallPath] = steamClientDir }
        return env
    }

    /// What the app must not pass on from its own environment: development knobs that would move the program to
    /// another runtime than the game's, and the loader's variables.
    public static func isInherited(_ key: String) -> Bool {
        key != EnvKey.runtimeRoot && key != EnvKey.variant && !key.hasPrefix("DYLD_")
    }
}
